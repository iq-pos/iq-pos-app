import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/screens/cash_shifts_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
    });
    final current = BusinessModuleService.instance.currentConfig;
    BusinessModuleService.instance.configNotifier.value = current.copyWith(
      moduleDineIn: true,
      moduleQuickSale: true,
      moduleSmartOrdering: true,
    );
  });

  String todayDateStr() {
    final now = DateTime.now();
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  testWidgets('Active Shift option is present on the left side of Shift History option', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final requestedUrls = <Uri>[];
    final mockClient = MockClient((request) async {
      requestedUrls.add(request.url);
      if (request.url.path.endsWith('/api/terminals')) {
        return http.Response(jsonEncode({'success': true, 'terminals': []}), 200);
      }
      if (request.url.path.endsWith('/api/cash-float/shifts')) {
        return http.Response(jsonEncode({
          'success': true,
          'shifts': [],
          'total': 0,
        }), 200);
      }
      if (request.url.path.endsWith('/api/cash-float/current')) {
        return http.Response(jsonEncode({
          'success': true,
          'isOpen': false,
          'shift': null,
        }), 200);
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });

    TerminalService.instance.client = mockClient;
    CashFloatService.instance.client = mockClient;

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CashShiftsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Verify TabBar options
    expect(find.text('Active Shift'), findsOneWidget);
    expect(find.text('Shift History'), findsOneWidget);
    expect(find.text('Daily Consolidated Report'), findsOneWidget);
    expect(find.text('Terminal Shift Report'), findsOneWidget);

    // Active Shift is on the left side of Shift History
    final activeShiftDx = tester.getTopLeft(find.text('Active Shift')).dx;
    final shiftHistoryDx = tester.getTopLeft(find.text('Shift History')).dx;
    expect(activeShiftDx, lessThan(shiftHistoryDx));

    // Verify default view is Shift History (Today's Shifts)
    // /api/cash-float/shifts called with today's date
    final today = todayDateStr();
    final shiftCalls = requestedUrls.where((u) => u.path.endsWith('/api/cash-float/shifts')).toList();
    expect(shiftCalls, isNotEmpty);
    expect(shiftCalls.first.queryParameters['startDate'], equals(today));
    expect(shiftCalls.first.queryParameters['endDate'], equals(today));

    // Verify /api/cash-float/current was NOT called by Shift History!
    final currentCalls = requestedUrls.where((u) => u.path.endsWith('/api/cash-float/current')).toList();
    expect(currentCalls, isEmpty, reason: 'Shift History must not call /api/cash-float/current continuously');
  });

  testWidgets('Default Shift History Filter displays Today\'s Shifts and does not continuously loop', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    int shiftCallsCount = 0;
    int currentCallsCount = 0;

    final mockClient = MockClient((request) async {
      if (request.url.path.endsWith('/api/terminals')) {
        return http.Response(jsonEncode({'success': true, 'terminals': []}), 200);
      }
      if (request.url.path.endsWith('/api/cash-float/shifts')) {
        shiftCallsCount++;
        return http.Response(jsonEncode({
          'success': true,
          'shifts': [
            {
              'id': 10,
              'shift_number': 'SHIFT-TODAY-001',
              'terminal_id': 1,
              'terminal_name': 'Main POS',
              'terminal_type': 'Primary',
              'opened_by': 1,
              'opened_by_username': 'cashier',
              'opened_at': '${todayDateStr()}T09:00:00.000Z',
              'closed_at': null,
              'status': 'Open',
              'opening_float': 500.0,
              'expected_cash': 1500.0,
              'actual_cash': null,
              'discrepancy': null,
              'round_off': 0.0,
              'total_shift_revenue': 1000.0,
              'total_collection': 1000.0,
            }
          ],
          'total': 1,
        }), 200);
      }
      if (request.url.path.endsWith('/api/cash-float/current')) {
        currentCallsCount++;
        return http.Response(jsonEncode({
          'success': true,
          'isOpen': true,
          'shift': {
            'id': 10,
            'shift_number': 'SHIFT-TODAY-001',
            'status': 'Open',
            'opened_at': '${todayDateStr()}T09:00:00.000Z',
          },
        }), 200);
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });

    TerminalService.instance.client = mockClient;
    CashFloatService.instance.client = mockClient;

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CashShiftsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Today's shift card is rendered
    expect(find.text('Shift #SHIFT-TODAY-001'), findsOneWidget);

    // Initial shift calls count should be exactly 1
    expect(shiftCallsCount, equals(1));
    expect(currentCallsCount, equals(0));

    // Wait several frames and pump to verify no continuous background calls occur
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();

    expect(shiftCallsCount, equals(1), reason: 'No repeated continuous calls should be triggered');
    expect(currentCallsCount, equals(0));
  });

  testWidgets('Clicking Active Shift tab fetches only active shift data and displays it without date filter', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final requestedUrls = <Uri>[];
    final mockClient = MockClient((request) async {
      requestedUrls.add(request.url);
      if (request.url.path.endsWith('/api/terminals')) {
        return http.Response(jsonEncode({'success': true, 'terminals': []}), 200);
      }
      if (request.url.path.endsWith('/api/cash-float/shifts')) {
        return http.Response(jsonEncode({
          'success': true,
          'shifts': [],
          'total': 0,
        }), 200);
      }
      if (request.url.path.endsWith('/api/cash-float/current')) {
        // Shift was opened 3 days ago!
        return http.Response(jsonEncode({
          'success': true,
          'isOpen': true,
          'shift': {
            'id': 7,
            'shift_number': 'SHIFT-PREV-007',
            'terminal_id': 1,
            'terminal_name': 'Main POS',
            'terminal_type': 'Primary',
            'opened_by': 1,
            'opened_by_username': 'manager',
            'opened_at': '2026-11-20T08:00:00.000Z',
            'closed_at': null,
            'status': 'Open',
            'opening_float': 1000.0,
            'expected_cash': 2500.0,
            'actual_cash': null,
            'discrepancy': null,
            'round_off': 0.0,
            'total_shift_revenue': 1500.0,
            'total_collection': 1500.0,
          },
        }), 200);
      }
      return http.Response(jsonEncode({'success': true}), 200);
    });

    TerminalService.instance.client = mockClient;
    CashFloatService.instance.client = mockClient;

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CashShiftsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    requestedUrls.clear();

    // Click Active Shift tab
    await tester.tap(find.text('Active Shift'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    // Verify /api/cash-float/current was called
    expect(requestedUrls.any((u) => u.path.endsWith('/api/cash-float/current')), isTrue);
    // Verify /api/cash-float/shifts was NOT called!
    expect(requestedUrls.any((u) => u.path.endsWith('/api/cash-float/shifts')), isFalse);

    // Active shift opened on previous date is displayed!
    expect(find.text('Shift #SHIFT-PREV-007'), findsOneWidget);
    expect(find.text('Live Active Shift: Shift #SHIFT-PREV-007'), findsOneWidget);

    requestedUrls.clear();

    // Click Shift History tab -> returns to default Today's Shifts view
    await tester.tap(find.text('Shift History'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    // Verify /api/cash-float/shifts was called with Today's date
    final today = todayDateStr();
    final returnShiftCalls = requestedUrls.where((u) => u.path.endsWith('/api/cash-float/shifts')).toList();
    expect(returnShiftCalls, isNotEmpty);
    expect(returnShiftCalls.first.queryParameters['startDate'], equals(today));
    expect(returnShiftCalls.first.queryParameters['endDate'], equals(today));
  });
}
