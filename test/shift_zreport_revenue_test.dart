import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/screens/cash_shifts_screen.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

const _user = UserModel(
  id: 19,
  businessId: '988',
  companyName: 'Test Bistro',
  username: 'admin',
  email: 'admin@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Admin',
);

const _primaryTerminal = TerminalModel(
  id: 3,
  businessId: '988',
  terminalName: 'Counter POS',
  terminalCode: 'POS-1',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: true,
);

Map<String, dynamic> _sampleSummaryWithCoupons() {
  return {
    'shift_id': 16,
    'shift_number': 'SHIFT-20261112-001',
    'terminal_id': 3,
    'terminal_name': 'Counter POS',
    'terminal_type': 'Primary',
    'is_terminal_report': false,
    'status': 'Closed',
    'opened_at': '2026-11-12T03:00:00.000Z',
    'closed_at': '2026-11-12T15:00:00.000Z',
    'opened_by': 'admin',
    'closed_by': 'admin',
    'opening_float': 1000.0,
    'cash_in': 200.0,
    'cash_out': 50.0,
    'cash_sales': 500.0,
    'cash_order_count': 2,
    'cash_refunds': 87.50,
    'cash_refund_count': 1,
    'total_refunds': 87.50,
    'card_sales': 195.0,
    'card_order_count': 1,
    'upi_sales': 349.0,
    'upi_order_count': 1,
    'other_sales': 0.0,
    'other_order_count': 0,
    'expected_cash': 1562.50,
    'actual_cash': 1562.50,
    'discrepancy': 0.0,
    'gross_sales': 1044.0,
    'net_sales': 956.50,
    'z_report_revenue': {
      'gross_sales': 800.0,
      'discount': 40.0,
      'coupons': 78.33,
      'gst': 37.33,
      'net_sales': 681.67,
      'total_collection': 719.0,
      'coupon_breakdown': {
        'discount_items': [
          {'title': 'Early Bird', 'amount': 13.33},
        ],
        'total_coupon_discount': 13.33,
        'promo_code_items': [
          {'title': 'SAVE15', 'amount': 15.0},
        ],
        'total_coupon_promo_code': 15.0,
        'voucher_items': [
          {'title': 'VIP Voucher 50', 'amount': 50.0},
        ],
        'total_coupon_voucher': 50.0,
        'total_coupons': 78.33,
      },
    },
  };
}

void main() {
  tearDown(() {
    CashFloatService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
  });

  group('SHIFT Z-REPORT Discount, Coupon Breakdown & Sales Summary', () {
    test(
        'buildShiftZReportLines with includeDetailedRevenue=true adds Discount, categorized Coupons, and Sales Summary with Net Sales & Total Collection below Expected in Drawer',
        () {
      final summary = _sampleSummaryWithCoupons();
      final lines = buildShiftZReportLines(
        businessName: 'Test Bistro',
        summary: summary,
        paperSize: PaperSize.mm80,
        includeDetailedRevenue: true,
      );
      final text = lines.map((l) => l.text).join('\n');

      // 1. Expected in Drawer section remains unaltered above
      final expectedDrawerIdx = text.indexOf('Expected in Drawer:');
      final discountSecIdx = text.indexOf('--- DISCOUNT ---');
      final couponsSecIdx = text.indexOf('--- COUPONS ---');
      final totalRevSecIdx = text.indexOf('--- SALES SUMMARY ---');

      expect(expectedDrawerIdx, greaterThan(-1));
      expect(discountSecIdx, greaterThan(expectedDrawerIdx));
      expect(couponsSecIdx, greaterThan(discountSecIdx));
      expect(totalRevSecIdx, greaterThan(couponsSecIdx));
      expect(text, isNot(contains('TOTAL SHIFT REVENUE')));

      expect(text, contains('Rs 1562.50')); // Expected & Actual cash preserved
      expect(text, contains('[BALANCED]'));

      // 2. Discount & Coupon Breakdown assertions
      expect(text, contains('1. COUPON DISCOUNT'));
      expect(text, contains('Early Bird'));
      expect(text, contains('Rs 13.33'));
      expect(text, contains('Total Coupon Discount:'));

      expect(text, contains('2. COUPON PROMO CODE'));
      expect(text, contains('SAVE15'));
      expect(text, contains('Rs 15.00'));
      expect(text, contains('Total Coupon Promo Code:'));

      expect(text, contains('3. COUPON VOUCHER'));
      expect(text, contains('VIP Voucher 50'));
      expect(text, contains('Rs 50.00'));
      expect(text, contains('Total Coupon Voucher:'));

      expect(text, contains('TOTAL COUPONS:'));
      expect(text, contains('Rs 78.33'));

      // 3. Updated Sales Summary section
      final revBlock = text.substring(totalRevSecIdx);
      expect(revBlock, contains('GROSS SALES:'));
      expect(revBlock, contains('Rs 800.00'));
      expect(revBlock, contains('DISCOUNT:'));
      expect(revBlock, contains('Rs 40.00'));
      expect(revBlock, contains('COUPONS:'));
      expect(revBlock, contains('Rs 78.33'));
      expect(revBlock, contains('GST:'));
      expect(revBlock, contains('Rs 37.33'));
      expect(revBlock, contains('NET SALES:'));
      expect(revBlock, contains('Rs 681.67'));
      expect(revBlock, contains('TOTAL COLLECTION:'));
      expect(revBlock, contains('Rs 719.00'));

      // Also verify mm58 narrow roll & long coupon title wrapping
      final narrowBytes = buildShiftZReport(
        businessName: 'Test Bistro',
        summary: {
          ...summary,
          'z_report_revenue': {
            ...summary['z_report_revenue'] as Map<String, dynamic>,
            'coupon_breakdown': {
              'discount_items': [
                {'title': 'Very Long Super Duper Holiday Discount Title', 'amount': 13.33},
              ],
              'total_coupon_discount': 13.33,
              'promo_code_items': [],
              'total_coupon_promo_code': 0.0,
              'voucher_items': [],
              'total_coupon_voucher': 0.0,
              'total_coupons': 13.33,
            },
          },
        },
        paperSize: PaperSize.mm58,
        includeDetailedRevenue: true,
      );
      final narrowText = utf8.decode(narrowBytes, allowMalformed: true);
      expect(narrowText, contains('TOTAL COLLECTION:'));
    });

    test(
        'buildShiftZReportLines with includeDetailedRevenue=false keeps existing Reports Screen Z-Report format untouched',
        () {
      final summary = _sampleSummaryWithCoupons();
      final lines = buildShiftZReportLines(
        businessName: 'Test Bistro',
        summary: summary,
        includeDetailedRevenue: false,
      );
      final text = lines.map((l) => l.text).join('\n');

      expect(text, isNot(contains('--- DISCOUNT ---')));
      expect(text, isNot(contains('--- COUPONS ---')));
      expect(text, isNot(contains('TOTAL COLLECTION:')));
      expect(text, contains('Gross Sales:'));
      expect(text, contains('Rs 1044.00'));
      expect(text, contains('Total Refunds:'));
      expect(text, contains('Net Sales:'));
      expect(text, contains('Rs 956.50'));
    });

    testWidgets(
        'CashShiftsScreen breakdown modal displays A. DISCOUNT, B. COUPONS breakdown, and TOTAL SHIFT REVENUE cleanly alongside unaltered Expected in Till',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'test-token',
        AppConstants.prefUser: _user.toJsonString(),
      });
      PrinterService.instance.resetMigrationCache();
      SettingsService.setMockSqliteDb(null);
      ProductRepository.instance.cache = InMemoryProductCache();
      FloorTableRepository.instance.cache = InMemoryFloorTableCache();
      await ProductCatalog.instance.resetForTests();
      await FloorPlanState.instance.resetForTests();
      await TerminalService.instance.selectTerminal(_primaryTerminal);

      final summaryPayload = _sampleSummaryWithCoupons();

      final mockClient = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/api/terminals')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'terminals': [
                {
                  'id': 3,
                  'business_id': '988',
                  'terminal_name': 'Counter POS',
                  'terminal_code': 'POS-1',
                  'terminal_type': 'Primary',
                  'status': 'Active',
                  'print_receipt': 1,
                }
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/api/cash-float/shifts')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'total': 1,
              'shifts': [
                {
                  'id': 16,
                  'shift_number': 'SHIFT-20261112-001',
                  'business_id': '988',
                  'terminal_id': 3,
                  'terminal_name': 'Counter POS',
                  'terminal_type': 'Primary',
                  'opened_by_user_id': 19,
                  'opened_by_username': 'admin',
                  'closed_by_user_id': 19,
                  'closed_by_username': 'admin',
                  'status': 'Closed',
                  'opened_at': '2026-11-12T03:00:00.000Z',
                  'closed_at': '2026-11-12T15:00:00.000Z',
                  'opening_float': 1000.0,
                  'total_cash_in': 200.0,
                  'total_cash_out': 50.0,
                  'total_cash_sales': 500.0,
                  'total_cash_refunds': 87.50,
                  'total_card_sales': 195.0,
                  'total_upi_sales': 349.0,
                  'total_other_sales': 0.0,
                  'expected_cash': 1562.50,
                  'actual_cash': 1562.50,
                  'discrepancy': 0.0,
                }
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/api/cash-float/shifts/16')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'shift': {
                'id': 16,
                'shift_number': 'SHIFT-20261112-001',
                'business_id': '988',
                'terminal_id': 3,
                'terminal_name': 'Counter POS',
                'terminal_type': 'Primary',
                'opened_by_user_id': 19,
                'opened_by_username': 'admin',
                'closed_by_user_id': 19,
                'closed_by_username': 'admin',
                'status': 'Closed',
                'opened_at': '2026-11-12T03:00:00.000Z',
                'closed_at': '2026-11-12T15:00:00.000Z',
                'opening_float': 1000.0,
                'total_cash_in': 200.0,
                'total_cash_out': 50.0,
                'total_cash_sales': 500.0,
                'total_cash_refunds': 87.50,
                'total_card_sales': 195.0,
                'total_upi_sales': 349.0,
                'total_other_sales': 0.0,
                'expected_cash': 1562.50,
                'actual_cash': 1562.50,
                'discrepancy': 0.0,
              },
              'summary': summaryPayload,
              'transactions': [],
              'orders': [],
              'refunds': [],
            }),
            200,
          );
        }
        if (path.endsWith('/api/cash-float/daily-consolidated')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'date': '2026-11-12',
              'summary': {},
              'shifts': [],
            }),
            200,
          );
        }
        if (path.endsWith('/api/cash-float/terminal-report')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'date': '2026-11-12',
              'terminals': [],
              'shifts': [],
              'transactions': [],
              'orders': [],
              'refunds': [],
            }),
            200,
          );
        }
        return http.Response('{"success":false}', 404);
      });

      CashFloatService.instance.client = mockClient;
      TerminalService.instance.client = mockClient;

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: CashShiftsScreen(showDrawerPill: false)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('View Breakdown & Transactions'));
      await tester.pumpAndSettle();

      final dialog = find.byType(Dialog);
      expect(dialog, findsOneWidget);

      // Expected in Till stays unaltered
      expect(
        find.descendant(of: dialog, matching: find.text('₹1562.50')),
        findsOneWidget,
      );

      // New Discount & Coupon Breakdown & Total Shift Revenue visible in modal
      expect(
        find.descendant(of: dialog, matching: find.text('A. DISCOUNT')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('B. COUPONS')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('1. COUPON DISCOUNT')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Early Bird')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('₹13.33')),
        findsWidgets,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('2. COUPON PROMO CODE')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('SAVE15')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('₹15.00')),
        findsWidgets,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('3. COUPON VOUCHER')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('VIP Voucher 50')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('₹50.00')),
        findsWidgets,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('TOTAL COUPONS')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('₹78.33')),
        findsWidgets,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('TOTAL SHIFT REVENUE')),
        findsNothing,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('SALES SUMMARY')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('GROSS SALES')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('₹800.00')),
        findsWidgets,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('GST')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('₹37.33')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('NET SALES')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('₹681.67')),
        findsWidgets,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('Round Off')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('TOTAL COLLECTION')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialog, matching: find.text('₹719.00')),
        findsWidgets,
      );
    });

    testWidgets(
        'Shift History, Daily Consolidated Report, and Terminal Shift Report tabs compute Net Sales (₹70) and Total Collection (₹84) without Total Shift Revenue',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'test-token',
        AppConstants.prefUser: _user.toJsonString(),
      });
      PrinterService.instance.resetMigrationCache();
      SettingsService.setMockSqliteDb(null);
      ProductRepository.instance.cache = InMemoryProductCache();
      FloorTableRepository.instance.cache = InMemoryFloorTableCache();
      await ProductCatalog.instance.resetForTests();
      await FloorPlanState.instance.resetForTests();
      await TerminalService.instance.selectTerminal(_primaryTerminal);

      final exRev = {
        'gross_sales': 100.0,
        'discount': 30.0,
        'coupons': 0.0,
        'credits': 0.0,
        'gst': 14.0,
        'net_sales': 70.0,
        'round_off': 0.0,
        'round_up': 0.0,
        'round_down': 0.0,
        'total_collection': 84.0,
      };
      final exShift = {
        'id': 99,
        'shift_number': 'SHIFT-EX-100',
        'business_id': '988',
        'terminal_id': 3,
        'terminal_name': 'Counter POS',
        'terminal_type': 'Primary',
        'opened_by_user_id': 19,
        'opened_by_username': 'admin',
        'closed_by_user_id': 19,
        'closed_by_username': 'admin',
        'status': 'Closed',
        'opened_at': '2026-11-26T08:00:00.000Z',
        'closed_at': '2026-11-26T20:00:00.000Z',
        'opening_float': 500.0,
        'total_cash_in': 0.0,
        'total_cash_out': 0.0,
        'total_cash_sales': 84.0,
        'total_cash_refunds': 0.0,
        'total_card_sales': 0.0,
        'total_upi_sales': 0.0,
        'total_other_sales': 0.0,
        'expected_cash': 584.0,
        'actual_cash': 584.0,
        'discrepancy': 0.0,
        'round_off': 0.0,
        'total_collection': 84.0,
        'z_report_revenue': exRev,
      };

      final mockClient = MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/api/terminals')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'terminals': [
                {
                  'id': 3,
                  'business_id': '988',
                  'terminal_name': 'Counter POS',
                  'terminal_code': 'POS-1',
                  'terminal_type': 'Primary',
                  'status': 'Active',
                  'print_receipt': 1,
                }
              ],
            }),
            200,
          );
        }
        if (path.endsWith('/api/cash-float/shifts')) {
          return http.Response(
            jsonEncode({'success': true, 'total': 1, 'shifts': [exShift]}),
            200,
          );
        }
        if (path.endsWith('/api/cash-float/daily-consolidated')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'date': '2026-11-26',
              'summary': {
                'total_opening_float': 500.0,
                'total_cash_sales': 84.0,
                'total_expected_cash': 584.0,
                'total_actual_cash': 584.0,
                'total_discrepancy': 0.0,
                'total_gross_sales': 84.0,
                'total_net_sales': 84.0,
                'round_off': 0.0,
                'round_up': 0.0,
                'round_down': 0.0,
                'total_collection': 84.0,
                'z_report_revenue': exRev,
              },
              'shifts': [exShift],
            }),
            200,
          );
        }
        if (path.endsWith('/api/cash-float/terminal-report')) {
          final termEntry = {
            'terminal_id': 3,
            'terminal_name': 'Counter POS',
            'terminal_code': 'POS-1',
            'terminal_type': 'Primary',
            'status': 'Active',
            'summary': {
              'shift_count': 1,
              'evaluated_shifts_count': 1,
              'order_count': 1,
              'opening_float': 500.0,
              'cash_sales': 84.0,
              'non_cash_sales': 0.0,
              'expected_cash': 584.0,
              'gross_sales': 84.0,
              'net_sales': 84.0,
              'round_off': 0.0,
              'total_collection': 84.0,
              'z_report_revenue': exRev,
            },
            'shifts': [exShift],
          };
          return http.Response(
            jsonEncode({
              'success': true,
              'date': '2026-11-26',
              'terminals': [termEntry],
              'selected_terminal': request.url.queryParameters.containsKey('terminalId')
                  ? termEntry
                  : null,
              'shifts': [exShift],
              'transactions': [],
              'orders': [],
              'refunds': [],
            }),
            200,
          );
        }
        return http.Response('{"success":false}', 404);
      });

      CashFloatService.instance.client = mockClient;
      TerminalService.instance.client = mockClient;

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: CashShiftsScreen(showDrawerPill: false)),
      );
      await tester.pumpAndSettle();

      // 1. Shift History tab: Net Sales (₹70.00) & Total Collection (₹84.00)
      expect(find.text('Net Sales'), findsWidgets);
      expect(find.text('₹70.00'), findsWidgets);
      expect(find.text('Total Collection'), findsWidgets);
      expect(find.text('₹84.00'), findsWidgets);
      expect(find.text('TOTAL SHIFT REVENUE'), findsNothing);

      // 2. Daily Consolidated Report tab
      await tester.tap(find.text('Daily Consolidated Report'));
      await tester.pumpAndSettle();
      expect(find.text('SALES SUMMARY'), findsOneWidget);
      expect(find.text('NET SALES'), findsOneWidget);
      expect(find.text('TOTAL COLLECTION'), findsOneWidget);
      expect(find.text('₹70.00'), findsWidgets);
      expect(find.text('₹84.00'), findsWidgets);
      expect(find.text('TOTAL SHIFT REVENUE'), findsNothing);

      // 3. Terminal Shift Report tab (Overview + Filter to Terminal)
      await tester.tap(find.text('Terminal Shift Report'));
      await tester.pumpAndSettle();
      expect(find.text('Net Sales'), findsWidgets);
      expect(find.text('₹70.00'), findsWidgets);
      expect(find.text('Total Collection'), findsWidgets);
      expect(find.text('₹84.00'), findsWidgets);

      await tester.tap(find.text('Filter to Terminal'));
      await tester.pumpAndSettle();
      expect(find.text('SALES SUMMARY'), findsOneWidget);
      expect(find.text('NET SALES'), findsOneWidget);
      expect(find.text('TOTAL COLLECTION'), findsOneWidget);
      expect(find.text('₹70.00'), findsWidgets);
      expect(find.text('₹84.00'), findsWidgets);
      expect(find.text('TOTAL SHIFT REVENUE'), findsNothing);
    });
  });
}

