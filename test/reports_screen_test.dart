import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/screens/reports_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/report_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/widgets/app_header.dart';
import 'package:flutter_frontend/widgets/thermal_receipt_preview.dart';

const _testUser = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'IQ Bistro Test',
  username: 'admin',
  email: 'admin@iq.test',
  phone: '9876543210',
  industry: 'Restaurant',
  role: 'Admin',
);

const _primaryTerminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'Front Counter POS',
  terminalCode: 'POS-01',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: true,
);

const _subTerminal = TerminalModel(
  id: 2,
  businessId: '100',
  terminalName: 'Patio Handheld',
  terminalCode: 'SUB-01',
  terminalType: 'Sub',
  status: 'Active',
  printReceipt: false,
);

Map<String, dynamic> _sampleTodaysPayload() {
  final today = ReportService.formatLocalDate(DateTime.now());
  return {
    'success': true,
    'date': today,
    'summary': {
      'shift_id': null,
      'shift_number': 'TODAY-$today',
      'terminal_id': null,
      'terminal_name': 'All Terminals (Consolidated)',
      'terminal_type': 'All',
      'is_terminal_report': false,
      'is_todays_report': true,
      'status': 'Closed',
      'opened_at': '$today 09:00:00',
      'closed_at': '$today 22:00:00',
      'opened_by': 'All Shifts',
      'closed_by': 'System Date',
      'opening_float': 1000.0,
      'cash_in': 250.0,
      'cash_out': 100.0,
      'cash_sales': 3200.0,
      'cash_order_count': 4,
      'cash_refunds': 200.0,
      'cash_refund_count': 1,
      'non_cash_refunds': 0.0,
      'non_cash_refund_count': 0,
      'total_refunds': 200.0,
      'total_refund_count': 1,
      'card_sales': 1500.0,
      'card_order_count': 2,
      'upi_sales': 800.0,
      'upi_order_count': 1,
      'other_sales': 0.0,
      'other_order_count': 0,
      'total_order_count': 7,
      'payment_breakdown': [
        {'payment_method': 'Cash', 'order_count': 4, 'total_amount': 3200.0},
        {'payment_method': 'Card', 'order_count': 2, 'total_amount': 1500.0},
        {'payment_method': 'UPI', 'order_count': 1, 'total_amount': 800.0},
      ],
      'gross_sales': 5500.0,
      'net_sales': 5300.0,
      'round_off': 0.05,
      'round_up': 0.10,
      'round_down': -0.05,
      'total_collection': 5355.05,
      'z_report_revenue': {
        'gross_sales': 5500.0,
        'discount': 150.0,
        'coupons': 250.0,
        'gst': 255.0,
        'net_sales': 5100.0,
        'round_off': 0.05,
        'round_up': 0.10,
        'round_down': -0.05,
        'total_collection': 5355.05,
        'coupon_breakdown': {
          'discount_items': [
            {'title': 'Lunch Deal', 'amount': 100.0},
          ],
          'total_coupon_discount': 100.0,
          'promo_code_items': [
            {'title': 'SAVE50', 'amount': 50.0},
          ],
          'total_coupon_promo_code': 50.0,
          'voucher_items': [
            {'title': 'VIP Voucher', 'amount': 100.0},
          ],
          'total_coupon_voucher': 100.0,
          'total_coupons': 250.0,
        },
      },
      'expected_cash': 4150.0,
      'actual_cash': 4150.0,
      'discrepancy': 0.0,
    },
  };
}

Map<String, dynamic> _sampleProductPayload() {
  final today = ReportService.formatLocalDate(DateTime.now());
  return {
    'success': true,
    'date': today,
    'categories': [
      {
        'category_name': 'Pizza',
        'total_sales': 1200.0,
        'products': [
          {
            'product_id': 11,
            'product_name': 'Margherita',
            'qty_sold': 10,
            'refund_qty': 2,
            'net_qty': 8,
            'net_amount': 800.0,
          },
          {
            'product_id': 12,
            'product_name': 'Pepperoni Feast',
            'qty_sold': 5,
            'refund_qty': 1,
            'net_qty': 4,
            'net_amount': 400.0,
          },
        ],
      },
      {
        'category_name': 'Beverages',
        'total_sales': 640.0,
        'products': [
          {
            'product_id': 21,
            'product_name': 'Cold Coffee',
            'qty_sold': 8,
            'refund_qty': 0,
            'net_qty': 8,
            'net_amount': 640.0,
          },
        ],
      },
    ],
    'summary': {
      'total_categories': 2,
      'total_products': 3,
      'total_qty_sold': 23,
      'total_refund_qty': 3,
      'total_net_qty': 20,
      'total_product_sales': 1840.0,
    },
  };
}

Map<String, dynamic> _sampleHourlyPayload() {
  final today = ReportService.formatLocalDate(DateTime.now());
  return {
    'success': true,
    'date': today,
    'hours': [
      {
        'hour': 12,
        'label': '12:00 - 12:59',
        'order_count': 3,
        'gross_sales': 1000.0,
        'gst': 45.0,
        'discount': 50.0,
        'coupon': 50.0,
        'net_sales': 945.0,
      },
      {
        'hour': 14,
        'label': '14:00 - 14:59',
        'order_count': 2,
        'gross_sales': 600.0,
        'gst': 30.0,
        'discount': 0.0,
        'coupon': 0.0,
        'net_sales': 630.0,
      },
    ],
    'summary': {
      'active_hours': 2,
      'total_orders': 5,
      'gross_sales': 1600.0,
      'gst': 75.0,
      'discount': 50.0,
      'coupon': 50.0,
      'net_sales': 1575.0,
    },
  };
}

void _installMockClients({
  required List<String> recordedRequests,
  bool includeProductCategoriesLong = false,
}) {
  final today = ReportService.formatLocalDate(DateTime.now());

  final mockClient = MockClient((req) async {
    recordedRequests.add('${req.method} ${req.url.path}');
    if (req.url.path == '/api/reports/today') {
      return http.Response(jsonEncode(_sampleTodaysPayload()), 200);
    }
    if (req.url.path == '/api/reports/products') {
      final payload = _sampleProductPayload();
      if (includeProductCategoriesLong) {
        final extraProducts = List.generate(
          20,
          (i) => {
            'product_id': 100 + i,
            'product_name': 'Item Row $i',
            'qty_sold': 3,
            'refund_qty': 0,
            'net_qty': 3,
            'net_amount': 300.0,
          },
        );
        (payload['categories'] as List).add({
          'category_name': 'Main Course',
          'total_sales': 6000.0,
          'products': extraProducts,
        });
      }
      return http.Response(jsonEncode(payload), 200);
    }
    if (req.url.path == '/api/reports/hourly') {
      return http.Response(jsonEncode(_sampleHourlyPayload()), 200);
    }
    if (req.url.path == '/api/reports/category') {
      return http.Response(jsonEncode(_sampleProductPayload()), 200);
    }
    if (req.url.path == '/api/terminals') {
      return http.Response(
        jsonEncode({
          'success': true,
          'terminals': [_primaryTerminal.toJson(), _subTerminal.toJson()],
        }),
        200,
      );
    }
    if (req.url.path == '/api/cash-float/terminal-report') {
      final tid = int.tryParse(req.url.queryParameters['terminalId'] ?? '') ?? 1;
      final isSub = tid == 2;
      return http.Response(
        jsonEncode({
          'success': true,
          'date': today,
          'selected_terminal': {
            'terminal_id': tid,
            'terminal_name':
                isSub ? _subTerminal.terminalName : _primaryTerminal.terminalName,
            'terminal_type': isSub ? 'Sub' : 'Primary',
            'summary': {
              'shift_count': 1,
              'order_count': 4,
              'cash_sales': isSub ? 400.0 : 1200.0,
              'gross_sales': isSub ? 400.0 : 2000.0,
              'net_sales': isSub ? 400.0 : 2000.0,
              'z_report_revenue': {
                'gross_sales': isSub ? 400.0 : 2000.0,
                'discount': isSub ? 20.0 : 50.0,
                'coupons': isSub ? 30.0 : 75.0,
                'gst': isSub ? 17.5 : 93.75,
                'net_sales': isSub ? 332.5 : 1781.25,
                'total_collection': isSub ? 332.5 : 1781.25,
                'coupon_breakdown': {
                  'discount_items': [
                    {'title': 'Sub Deal', 'amount': isSub ? 10.0 : 25.0},
                  ],
                  'total_coupon_discount': isSub ? 10.0 : 25.0,
                  'promo_code_items': [
                    {'title': 'TERM10', 'amount': isSub ? 10.0 : 25.0},
                  ],
                  'total_coupon_promo_code': isSub ? 10.0 : 25.0,
                  'voucher_items': [
                    {'title': 'Gift Card', 'amount': isSub ? 10.0 : 25.0},
                  ],
                  'total_coupon_voucher': isSub ? 10.0 : 25.0,
                  'total_coupons': isSub ? 30.0 : 75.0,
                },
              },
            },
          },
          'shifts': [
            {'id': 55, 'shift_number': 'SHIFT-55', 'status': 'Closed'},
          ],
        }),
        200,
      );
    }
    if (req.url.path == '/api/cash-float/summary/55') {
      final tid = int.tryParse(req.url.queryParameters['terminalId'] ?? '') ?? 1;
      final isSub = tid == 2;
      return http.Response(
        jsonEncode({
          'success': true,
          'summary': {
            'shift_id': 55,
            'shift_number': 'SHIFT-55',
            'terminal_id': tid,
            'terminal_name':
                isSub ? _subTerminal.terminalName : _primaryTerminal.terminalName,
            'terminal_type': isSub ? 'Sub' : 'Primary',
            'is_terminal_report': true,
            'status': 'Closed',
            'opened_at': '$today 09:00:00',
            'closed_at': '$today 21:00:00',
            'opened_by': 'admin',
            'closed_by': 'admin',
            'opening_float': isSub ? 0.0 : 500.0,
            'cash_in': 0.0,
            'cash_out': 0.0,
            'cash_sales': isSub ? 400.0 : 1200.0,
            'cash_order_count': isSub ? 1 : 2,
            'cash_refunds': 0.0,
            'cash_refund_count': 0,
            'total_refunds': 0.0,
            'card_sales': isSub ? 0.0 : 800.0,
            'card_order_count': isSub ? 0 : 2,
            'upi_sales': 0.0,
            'upi_order_count': 0,
            'other_sales': 0.0,
            'other_order_count': 0,
            'payment_breakdown': [
              {
                'payment_method': 'Cash',
                'order_count': isSub ? 1 : 2,
                'total_amount': isSub ? 400.0 : 1200.0,
              },
              if (!isSub)
                {'payment_method': 'Card', 'order_count': 2, 'total_amount': 800.0},
            ],
            'gross_sales': isSub ? 400.0 : 2000.0,
            'net_sales': isSub ? 400.0 : 2000.0,
            'z_report_revenue': {
              'gross_sales': isSub ? 400.0 : 2000.0,
              'discount': isSub ? 20.0 : 50.0,
              'coupons': isSub ? 30.0 : 75.0,
              'gst': isSub ? 17.5 : 93.75,
              'net_sales': isSub ? 332.5 : 1781.25,
              'total_collection': isSub ? 332.5 : 1781.25,
              'coupon_breakdown': {
                'discount_items': [
                  {'title': 'Sub Deal', 'amount': isSub ? 10.0 : 25.0},
                ],
                'total_coupon_discount': isSub ? 10.0 : 25.0,
                'promo_code_items': [
                  {'title': 'TERM10', 'amount': isSub ? 10.0 : 25.0},
                ],
                'total_coupon_promo_code': isSub ? 10.0 : 25.0,
                'voucher_items': [
                  {'title': 'Gift Card', 'amount': isSub ? 10.0 : 25.0},
                ],
                'total_coupon_voucher': isSub ? 10.0 : 25.0,
                'total_coupons': isSub ? 30.0 : 75.0,
              },
            },
            'expected_cash': isSub ? 400.0 : 1700.0,
            'actual_cash': isSub ? null : 1700.0,
            'discrepancy': isSub ? null : 0.0,
          },
        }),
        200,
      );
    }
    return http.Response('{"success":false,"message":"Not found"}', 404);
  });

  ReportService.instance.client = mockClient;
  TerminalService.instance.client = mockClient;
  CashFloatService.instance.client = mockClient;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _testUser.toJsonString(),
      AppConstants.prefTerminal: _primaryTerminal.toJsonString(),
    });
    PrinterService.instance.resetMigrationCache();
    await TerminalService.instance.loadStoredTerminal();
  });

  group('ESC/POS Thermal Line Builders', () {
    test('buildShiftZReport matches encodeThermalReceiptLines(buildShiftZReportLines)', () {
      final summary = Map<String, dynamic>.from(
        _sampleTodaysPayload()['summary'] as Map,
      );

      final directBytes = buildShiftZReport(
        businessName: 'IQ Bistro Test',
        addrLine1: '100 Main Road',
        phoneNumber: '9876543210',
        summary: summary,
        paperSize: PaperSize.mm80,
      );
      final lineBytes = encodeThermalReceiptLines(
        buildShiftZReportLines(
          businessName: 'IQ Bistro Test',
          addrLine1: '100 Main Road',
          phoneNumber: '9876543210',
          summary: summary,
          paperSize: PaperSize.mm80,
        ),
      );

      expect(directBytes, equals(lineBytes));
    });

    test("buildShiftZReportLines for Today's Report omits Cash Float, Cash In, Cash Out and drawer calculation, showing only Cash Sales and Refunds", () {
      final summary = Map<String, dynamic>.from(
        _sampleTodaysPayload()['summary'] as Map,
      );

      final lines = buildShiftZReportLines(
        businessName: 'IQ Bistro Test',
        summary: summary,
        isTodaysReport: true,
      );

      final textBlob = lines.map((l) => l.text).join('\n');

      // Must NOT contain Cash Float / Cash In / Cash Out or drawer reconciliation
      expect(textBlob, isNot(contains('Opening Float:')));
      expect(textBlob, isNot(contains('Cash In')));
      expect(textBlob, isNot(contains('Cash Out')));
      expect(textBlob, isNot(contains('Expected in Drawer:')));
      expect(textBlob, isNot(contains('Actual Counted Cash:')));
      expect(textBlob, isNot(contains('Discrepancy (Variance):')));

      // Must contain Cash Sales and Cash Refunds
      expect(textBlob, contains('--- CASH RECONCILIATION ---'));
      expect(textBlob, contains('(+) Cash Sales (4 orders):'));
      expect(textBlob, contains('(-) Cash Refunds (1 refunds):'));
    });

    test("buildShiftZReportLines for Today's Report removes Total Shift section, adds Net Sales excluding GST, and fixes Total Collection including GST", () {
      final summary = {
        'is_todays_report': true,
        'shift_number': 'TODAY (2026-11-26)',
        'terminal_name': 'All Terminals',
        'status': 'Closed',
        'cash_sales': 84.0,
        'cash_order_count': 1,
        'gross_sales': 84.0,
        'net_sales': 84.0,
        'z_report_revenue': {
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
        },
      };

      final lines = buildShiftZReportLines(
        businessName: 'IQ Bistro Test',
        summary: summary,
        includeDetailedRevenue: true,
        isTodaysReport: true,
      );
      final textBlob = lines.map((l) => l.text).join('\n');

      expect(textBlob, isNot(contains('--- TOTAL SHIFT REVENUE ---')));
      expect(textBlob, isNot(contains('TOTAL SHIFT REVENUE:')));
      expect(textBlob, contains('--- SALES SUMMARY ---'));
      expect(textBlob, contains('GROSS SALES:'));
      expect(textBlob, contains('Rs 100.00'));
      expect(textBlob, contains('DISCOUNT:'));
      expect(textBlob, contains('Rs 30.00'));
      expect(textBlob, contains('GST:'));
      expect(textBlob, contains('Rs 14.00'));
      expect(textBlob, contains('NET SALES:'));
      expect(textBlob, contains('Rs 70.00'));
      expect(textBlob, contains('TOTAL COLLECTION:'));
      expect(textBlob, contains('Rs 84.00'));

      final netIdx = textBlob.indexOf('NET SALES:');
      final colIdx = textBlob.indexOf('TOTAL COLLECTION:');
      expect(netIdx, lessThan(colIdx));
    });

    test('buildShiftZReportLines for standard Shift Z-Report retains Opening Float, Cash In, Cash Out, and Expected in Drawer', () {
      final summary = Map<String, dynamic>.from(
        _sampleTodaysPayload()['summary'] as Map,
      );
      summary['is_todays_report'] = false;
      summary['shift_number'] = 'SHIFT-001';

      final lines = buildShiftZReportLines(
        businessName: 'IQ Bistro Test',
        summary: summary,
        isTodaysReport: false,
      );

      final textBlob = lines.map((l) => l.text).join('\n');

      expect(textBlob, contains('Opening Float:'));
      expect(textBlob, contains('(+) Cash In / Float In:'));
      expect(textBlob, contains('(-) Cash Out / Payouts:'));
      expect(textBlob, contains('(+) Cash Sales (4 orders):'));
      expect(textBlob, contains('(-) Cash Refunds (1 refunds):'));
      expect(textBlob, contains('Expected in Drawer:'));
    });

    test('buildProductReportLines formats category headers, separators, refund quantities, and total sales', () {
      final payload = _sampleProductPayload();
      final lines = buildProductReportLines(
        businessName: 'IQ Bistro Test',
        targetDate: payload['date'] as String,
        categories: (payload['categories'] as List)
            .cast<Map<String, dynamic>>(),
        summary: payload['summary'] as Map<String, dynamic>,
        paperSize: PaperSize.mm80,
        printedAt: '2026-11-12 18:00',
      );
      final joined = lines.map((l) => l.text).join('\n');

      expect(joined, contains('PRODUCT REPORT'));
      expect(joined, contains('Pizza - 15'));
      expect(joined, contains('Margherita'));
      expect(joined, contains('Beverages - 8'));
      expect(joined, contains('Cold Coffee'));
      expect(joined, contains('Total Qty'));
      expect(joined, contains('Total Return Qty'));
      expect(joined, contains('Sub Total'));
      expect(joined, contains('Total Product Sales:'));
      expect(joined, contains('Rs 1840.00'));

      // 58mm narrow build should also produce identical bytes helper cleanly
      final bytes58 = buildProductReport(
        businessName: 'IQ Bistro Test',
        targetDate: payload['date'] as String,
        categories: (payload['categories'] as List)
            .cast<Map<String, dynamic>>(),
        summary: payload['summary'] as Map<String, dynamic>,
        paperSize: PaperSize.mm58,
        printedAt: '2026-11-12 18:00',
      );
      expect(bytes58, isNotEmpty);
    });

    test('buildCategoryReportLines groups products by category with category subtotals and overall summary', () {
      final payload = _sampleProductPayload();
      final lines = buildCategoryReportLines(
        businessName: 'IQ Bistro Test',
        targetDate: payload['date'] as String,
        categories: (payload['categories'] as List)
            .cast<Map<String, dynamic>>(),
        summary: payload['summary'] as Map<String, dynamic>,
        paperSize: PaperSize.mm80,
        printedAt: '2026-11-12 18:00',
      );
      final joined = lines.map((l) => l.text).join('\n');

      expect(joined, contains('CATEGORY REPORT'));
      expect(joined, contains('CATEGORY SALES SUMMARY'));
      expect(joined, contains('Pizza - 15'));
      expect(joined, contains('Beverages - 8'));
      expect(joined, contains('Margherita'));
      expect(joined, contains('Pepperoni Feast'));
      expect(joined, contains('Cold Coffee'));
      expect(joined, contains('Sub Total (Pizza)'));
      expect(joined, contains('Sub Total (Beverages)'));
      // Bottom summary
      expect(joined, contains('Total Qty'));
      expect(joined, contains('Total Return Qty'));
      expect(joined, contains('Sub Total'));
      expect(joined, contains('Rs 1840.00'));

      // 58mm build
      final bytes58 = buildCategoryReport(
        businessName: 'IQ Bistro Test',
        targetDate: payload['date'] as String,
        categories: (payload['categories'] as List)
            .cast<Map<String, dynamic>>(),
        summary: payload['summary'] as Map<String, dynamic>,
        paperSize: PaperSize.mm58,
        printedAt: '2026-11-12 18:00',
      );
      expect(bytes58, isNotEmpty);
    });

    test('buildHourlyReportLines prints active hours with Gross Sales, GST, Discount, Coupon, Net Sales and daily totals', () {
      final payload = _sampleHourlyPayload();
      final lines = buildHourlyReportLines(
        businessName: 'IQ Bistro Test',
        targetDate: payload['date'] as String,
        hours: (payload['hours'] as List).cast<Map<String, dynamic>>(),
        summary: payload['summary'] as Map<String, dynamic>,
        paperSize: PaperSize.mm80,
        printedAt: '2026-11-12 18:00',
      );
      final joined = lines.map((l) => l.text).join('\n');

      expect(joined, contains('HOURLY REPORT'));
      expect(joined, contains('12:00 - 12:59'));
      expect(joined, contains('Gross Sales:'));
      expect(joined, contains('GST:'));
      expect(joined, contains('Discount:'));
      expect(joined, contains('Coupon:'));
      expect(joined, contains('Net Sales:'));
      expect(joined, contains('--- DAILY TOTALS ---'));
      expect(joined, contains('Total Net Sales:'));
      expect(joined, contains('Rs 1575.00'));
    });
  });

  group('Header Settings Dropdown & Reports Navigation', () {
    testWidgets('Settings dropdown displays Reports directly above Analysis and selects PosSection.reports', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(
          businessId: '100',
          moduleQuickSale: true,
          moduleAnalyticsDashboard: true,
        ),
      );
      addTearDown(BusinessModuleService.instance.resetToDefault);

      PosSection? chosen;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                AppHeader(
                  activeSection: PosSection.quickSale,
                  onSectionSelected: (s) => chosen = s,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      final reportsFinder = find.text('Reports');
      final analysisFinder = find.text('Analysis');
      expect(reportsFinder, findsOneWidget);
      expect(analysisFinder, findsOneWidget);

      final reportsRect = tester.getRect(reportsFinder);
      final analysisRect = tester.getRect(analysisFinder);
      expect(reportsRect.bottom, lessThanOrEqualTo(analysisRect.top));

      await tester.tap(reportsFinder);
      await tester.pumpAndSettle();
      expect(chosen, PosSection.reports);
    });
  });

  group('ReportsScreen Widget Behaviour', () {
    testWidgets("defaults to Today's Report with left/right layout and switches cleanly between Product, Hourly, and Terminal Shift reports", (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final requests = <String>[];
      _installMockClients(
        recordedRequests: requests,
        includeProductCategoriesLong: true,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: ReportsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Default selection = Today's Report, NO Dropdown on Reports screen.
      expect(find.byType(DropdownButton<Object>), findsNothing);
      expect(find.text("Today's Report"), findsWidgets);

      final leftHeaderFinder = find.byKey(const Key('reports_left_header'));
      final rightHeaderFinder = find.byKey(const Key('reports_right_header'));
      expect(leftHeaderFinder, findsOneWidget);
      expect(rightHeaderFinder, findsOneWidget);
      expect(
        find.descendant(of: leftHeaderFinder, matching: find.text('Reports')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: rightHeaderFinder,
          matching: find.text("Today's Report"),
        ),
        findsOneWidget,
      );

      final leftRect = tester.getRect(leftHeaderFinder);
      final rightRect = tester.getRect(rightHeaderFinder);
      expect(leftRect.top, equals(rightRect.top));
      expect(leftRect.bottom, equals(rightRect.bottom));
      expect(leftRect.height, equals(rightRect.height));

      // Default view is Normal View (full-width, not ThermalReceiptPreview).
      expect(find.byKey(const Key('reports_view_toggle')), findsOneWidget);
      expect(find.byKey(const Key('reports_normal_view_scroll')), findsOneWidget);
      expect(find.byType(ThermalReceiptPreview), findsNothing);

      // Switch to Receipt View to verify exact existing receipt layout.
      await tester.tap(find.byKey(const Key('reports_view_receipt_btn')));
      await tester.pumpAndSettle();

      expect(find.byType(ThermalReceiptPreview), findsOneWidget);
      expect(find.textContaining('*** SHIFT Z-REPORT ***'), findsOneWidget);
      expect(find.textContaining('All Terminals (Consolidated)'), findsOneWidget);
      expect(find.textContaining('Opening Float:'), findsNothing);
      expect(find.textContaining('Cash In'), findsNothing);
      expect(find.textContaining('Cash Out'), findsNothing);
      expect(find.textContaining('Expected in Drawer:'), findsNothing);
      expect(find.textContaining('(+) Cash Sales (4 orders):'), findsOneWidget);
      expect(find.textContaining('(-) Cash Refunds (1 refunds):'), findsOneWidget);
      expect(find.textContaining('--- DISCOUNT ---'), findsOneWidget);
      expect(find.textContaining('--- COUPONS ---'), findsOneWidget);
      expect(find.textContaining('1. COUPON DISCOUNT'), findsOneWidget);
      expect(find.textContaining('Lunch Deal'), findsOneWidget);
      expect(find.textContaining('2. COUPON PROMO CODE'), findsOneWidget);
      expect(find.textContaining('SAVE50'), findsOneWidget);
      expect(find.textContaining('3. COUPON VOUCHER'), findsOneWidget);
      expect(find.textContaining('VIP Voucher'), findsOneWidget);
      expect(find.textContaining('TOTAL COUPONS:'), findsOneWidget);
      expect(find.textContaining('--- ROUND OFF ---'), findsOneWidget);
      expect(find.textContaining('ROUND OFF:'), findsOneWidget);
      expect(find.textContaining('ROUND UP:'), findsOneWidget);
      expect(find.textContaining('ROUND DOWN:'), findsOneWidget);
      expect(find.textContaining('--- TOTAL SHIFT REVENUE ---'), findsNothing);
      expect(find.textContaining('TOTAL SHIFT REVENUE:'), findsNothing);
      expect(find.textContaining('--- SALES SUMMARY ---'), findsOneWidget);
      expect(find.textContaining('GROSS SALES:'), findsOneWidget);
      expect(find.textContaining('Rs 5500.00'), findsWidgets);
      expect(find.textContaining('GST:'), findsOneWidget);
      expect(find.textContaining('NET SALES:'), findsOneWidget);
      expect(find.textContaining('Rs 5100.00'), findsWidgets);
      expect(find.textContaining('TOTAL COLLECTION:'), findsOneWidget);
      expect(find.textContaining('Rs 5355.05'), findsWidgets);
      expect(requests, contains('GET /api/reports/today'));

      // Switch to Product Report
      await tester.tap(find.text('Product Report').first);
      await tester.pumpAndSettle();

      expect(find.textContaining('PRODUCT REPORT'), findsOneWidget);
      expect(find.textContaining('Pizza - 15'), findsOneWidget);
      expect(find.textContaining('Beverages - 8'), findsOneWidget);
      expect(find.textContaining('Margherita'), findsOneWidget);
      expect(find.textContaining('Total Return Qty'), findsWidgets);
      expect(find.textContaining('Rs 1840.00'), findsOneWidget);
      expect(requests, contains('GET /api/reports/products'));

      // Verify vertical scrolling works on lengthy Product Report preview
      final previewFinder = find.byType(ThermalReceiptPreview);
      final scrollable = find.descendant(
        of: previewFinder,
        matching: find.byType(SingleChildScrollView),
      );
      expect(scrollable, findsOneWidget);
      await tester.drag(scrollable, const Offset(0, -400));
      await tester.pumpAndSettle();
      final err3 = tester.takeException();
      if (err3 != null) {
        debugPrint('DEBUG_OVERFLOW_DETAILS: $err3');
      }
      expect(err3, isNull);

      // Switch to Hourly Report
      await tester.tap(find.text('Hourly Report').first);
      await tester.pumpAndSettle();

      expect(find.textContaining('HOURLY REPORT'), findsOneWidget);
      expect(find.textContaining('12:00 - 12:59'), findsOneWidget);
      expect(find.textContaining('14:00 - 14:59'), findsOneWidget);
      expect(find.textContaining('Gross Sales:'), findsWidgets);
      expect(find.textContaining('GST:'), findsWidgets);
      expect(find.textContaining('Discount:'), findsWidgets);
      expect(find.textContaining('Coupon:'), findsWidgets);
      expect(find.textContaining('Net Sales:'), findsWidgets);
      expect(requests, contains('GET /api/reports/hourly'));

      // Switch to Category Report
      await tester.tap(find.text('Category Report').first);
      await tester.pumpAndSettle();

      expect(find.textContaining('CATEGORY REPORT'), findsOneWidget);
      expect(find.textContaining('CATEGORY SALES SUMMARY'), findsOneWidget);
      expect(find.textContaining('Margherita'), findsOneWidget);
      expect(find.textContaining('Pepperoni Feast'), findsOneWidget);
      expect(find.textContaining('Cold Coffee'), findsOneWidget);
      expect(find.textContaining('Pizza - 15'), findsOneWidget);
      expect(find.textContaining('Beverages - 8'), findsOneWidget);
      expect(find.textContaining('Sub Total (Pizza)'), findsOneWidget);
      expect(find.textContaining('Sub Total (Beverages)'), findsOneWidget);
      expect(find.textContaining('Total Qty'), findsWidgets);
      expect(find.textContaining('Total Return Qty'), findsWidgets);
      expect(find.textContaining('Sub Total'), findsWidgets);
      expect(find.textContaining('Rs 1840.00'), findsOneWidget);
      expect(requests, contains('GET /api/reports/category'));
    });

    testWidgets('Print Report respects PrintGate on Sub terminal and reports missing printer cleanly on Primary', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1366, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      _installMockClients(recordedRequests: []);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: ReportsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Primary terminal with no printer configured -> clear SnackBar error
      await tester.tap(find.text('Print Report'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining('No printer has report printing enabled'),
        findsOneWidget,
      );

      // Dismiss/expire first snackbar cleanly
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // Switch active device to Sub terminal -> PrintGate snackbar explains rule
      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'test-token',
        AppConstants.prefUser: _testUser.toJsonString(),
        AppConstants.prefTerminal: _subTerminal.toJsonString(),
      });
      await TerminalService.instance.loadStoredTerminal();

      await tester.tap(find.text('Print Report'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Sub terminal'), findsOneWidget);
    });

    testWidgets("keeps left Reports header and right Today's Report header aligned across medium-wide viewports and renders cleanly on compact width", (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(820, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      _installMockClients(recordedRequests: []);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: ReportsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final leftRect = tester.getRect(find.byKey(const Key('reports_left_header')));
      final rightRect = tester.getRect(find.byKey(const Key('reports_right_header')));
      expect(leftRect.top, equals(rightRect.top));
      expect(leftRect.bottom, equals(rightRect.bottom));
      expect(leftRect.height, equals(rightRect.height));
      expect(tester.takeException(), isNull);

      // Compact (<720) switches cleanly without errors
      tester.view.physicalSize = const Size(640, 800);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reports_right_header')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets("Today's Report omits payment order count in Total Refunds while keeping Total Refunded Orders count", (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      _installMockClients(recordedRequests: []);
      final customPayload = _sampleTodaysPayload();
      final sum = Map<String, dynamic>.from(customPayload['summary'] as Map);
      sum['total_refunded_orders'] = 3;
      sum['total_refunds'] = 250.0;
      sum['refund_breakdown'] = [
        {
          'payment_method': 'Cash',
          'refunded_order_count': 1,
          'refund_count': 1,
          'total_amount': 100.0,
        },
        {
          'payment_method': 'Google Pay',
          'refunded_order_count': 2,
          'refund_count': 2,
          'total_amount': 150.0,
        },
      ];
      customPayload['summary'] = sum;

      ReportService.instance.client = MockClient((req) async {
        if (req.url.path == '/api/reports/today') {
          return http.Response(jsonEncode(customPayload), 200);
        }
        return http.Response('{"success":false,"message":"Not found"}', 404);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: ReportsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('reports_view_receipt_btn')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Total Refunded Orders:'), findsOneWidget);
      final refundedOrdersWidget = find.byWidgetPredicate(
        (w) => w is Text && (w.data?.contains('Total Refunded Orders:') ?? false) && (w.data?.contains('3') ?? false),
      );
      expect(refundedOrdersWidget, findsOneWidget);

      expect(find.textContaining('Cash:'), findsOneWidget);
      expect(find.textContaining('Google Pay:'), findsOneWidget);
      expect(find.textContaining('Rs 100.00'), findsWidgets);
      expect(find.textContaining('Rs 150.00'), findsWidgets);
      expect(find.textContaining('Total Refund Amount:'), findsOneWidget);
      expect(find.textContaining('Rs 250.00'), findsWidgets);
      expect(find.textContaining('Cash (1 orders):'), findsNothing);
      expect(find.textContaining('Google Pay (2 orders):'), findsNothing);
    });

    testWidgets(
      'Print Report button stays visible with loader across all four report sections while printing',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(() {
          PrinterService.reportPrintDispatcherOverride = null;
        });

        _installMockClients(recordedRequests: []);
        await PrinterService.instance.create(
          printerName: 'Report Printer',
          connectionType: 'usb',
          usbDeviceKey: 'Report Printer',
          printReports: true,
        );

        var gate = Completer<void>();
        PrinterService.reportPrintDispatcherOverride = (printer, buffer) async {
          await gate.future;
        };

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const Scaffold(body: ReportsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        const sections = [
          "Today's Report",
          'Product Report',
          'Category Report',
          'Hourly Report',
        ];

        for (final section in sections) {
          if (section != "Today's Report") {
            await tester.tap(find.text(section));
            await tester.pumpAndSettle();
          }

          gate = Completer<void>();
          final printBtn = find.widgetWithText(ElevatedButton, 'Print Report');
          expect(printBtn, findsOneWidget, reason: 'Print button missing on $section');

          await tester.tap(printBtn);
          await tester.pump();
          await tester.pump();

          final printingBtn = find.widgetWithText(ElevatedButton, 'Printing...');
          expect(printingBtn, findsOneWidget, reason: 'Printing state missing on $section');
          expect(
            find.descendant(
              of: printingBtn,
              matching: find.byType(CircularProgressIndicator),
            ),
            findsOneWidget,
            reason: 'Loader missing inside Print button on $section',
          );

          final buttonWidget = tester.widget<ElevatedButton>(printingBtn);
          expect(
            buttonWidget.style?.backgroundColor?.resolve({WidgetState.disabled}),
            AppConstants.posGreen.withValues(alpha: 0.85),
            reason: 'Disabled print button background invisible in dark theme on $section',
          );
          expect(
            buttonWidget.style?.foregroundColor?.resolve({WidgetState.disabled}),
            Colors.white,
            reason: 'Disabled print button foreground invisible in dark theme on $section',
          );

          gate.complete();
          await tester.pumpAndSettle();
          expect(find.widgetWithText(ElevatedButton, 'Print Report'), findsOneWidget);
        }
      },
    );

    testWidgets(
      'removes Product with Modifier Report and toggles modifier breakdown exclusively inside Product Report receipt',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1366, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final payloadWithModifiers = {
          'success': true,
          'date': ReportService.formatLocalDate(DateTime.now()),
          'categories': [
            {
              'category_name': 'Pizza',
              'total_qty': 2,
              'total_refund_qty': 0,
              'total_net_qty': 2,
              'total_amount': 800.0,
              'products': [
                {
                  'product_id': 11,
                  'product_name': 'Margherita',
                  'qty_sold': 2,
                  'refund_qty': 0,
                  'net_qty': 2,
                  'net_amount': 800.0,
                  'base_net_amount': 700.0,
                  'modifiers': [
                    {
                      'modifier_name': 'Extra Cheese',
                      'qty_sold': 5,
                      'net_qty': 5,
                      'net_amount': 100.0,
                    },
                  ],
                },
              ],
            },
          ],
          'summary': {
            'total_categories': 1,
            'total_products': 1,
            'total_qty': 2,
            'total_refund_qty': 0,
            'total_net_qty': 2,
            'total_product_sales': 800.0,
          },
        };

        final client = MockClient((req) async {
          if (req.url.path == '/api/reports/today') {
            return http.Response(jsonEncode(_sampleTodaysPayload()), 200);
          }
          if (req.url.path == '/api/reports/products' ||
              req.url.path == '/api/reports/category') {
            return http.Response(jsonEncode(payloadWithModifiers), 200);
          }
          if (req.url.path == '/api/reports/hourly') {
            return http.Response(jsonEncode(_sampleHourlyPayload()), 200);
          }
          return http.Response('{"success":true}', 200);
        });
        ReportService.instance.client = client;

        await SettingsService.instance.setOrderReceiptDisplaySettings(
          showUserName: false,
          showUserRole: false,
          showCustomerName: false,
          showProductWithModifier: false,
        );

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: ReportsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Receipt View to verify exact receipt modifier lines.
        await tester.tap(find.byKey(const Key('reports_view_receipt_btn')));
        await tester.pumpAndSettle();

        // Product with Modifier Report option is completely removed
        expect(find.text('Product with Modifier Report'), findsNothing);

        // Open Product Report with toggle OFF -> combined entry only
        await tester.tap(find.text('Product Report').first);
        await tester.pumpAndSettle();
        expect(find.textContaining('Margherita'), findsOneWidget);
        expect(find.textContaining('Rs 800.00'), findsWidgets);
        expect(find.textContaining('Extra Cheese'), findsNothing);
        expect(find.textContaining('Rs 700.00'), findsNothing);

        // Enable Product with Modifier setting -> preview updates automatically
        await SettingsService.instance.setOrderReceiptDisplaySettings(
          showUserName: false,
          showUserRole: false,
          showCustomerName: false,
          showProductWithModifier: true,
        );
        await tester.pumpAndSettle();

        expect(find.textContaining('Rs 700.00'), findsOneWidget);
        expect(find.textContaining('> Extra Cheese'), findsOneWidget);
        expect(find.textContaining('Rs 100.00'), findsOneWidget);
        expect(find.textContaining('Rs 800.00'), findsWidgets);

        // Category Report groups by category and displays modifiers + base + combined total
        await tester.tap(find.text('Category Report').first);
        await tester.pumpAndSettle();
        expect(find.textContaining('CATEGORY REPORT'), findsOneWidget);
        expect(find.textContaining('> Extra Cheese'), findsOneWidget);
        expect(find.textContaining('Rs 700.00'), findsOneWidget);
        expect(find.textContaining('Rs 100.00'), findsOneWidget);
        expect(find.textContaining('Rs 800.00'), findsWidgets);
      },
    );

    testWidgets(
      'defaults to full-width Normal View on all 4 reports, toggles cleanly to Receipt View, and resets to Normal View on reopen with zero persistence',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1366, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final requests = <String>[];
        _installMockClients(recordedRequests: requests);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: ReportsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Toggle lives on the right side of the report header.
        final rightHeader = find.byKey(const Key('reports_right_header'));
        final toggle = find.byKey(const Key('reports_view_toggle'));
        expect(find.descendant(of: rightHeader, matching: toggle), findsOneWidget);
        expect(tester.getCenter(toggle).dx, greaterThan(tester.getCenter(rightHeader).dx));

        // 1. Today's Report opens in Normal View by default.
        expect(find.byKey(const Key('reports_normal_view_scroll')), findsOneWidget);
        expect(find.byType(ThermalReceiptPreview), findsNothing);
        expect(find.text('Gross Sales'), findsWidgets);
        expect(find.text('Total Collection'), findsWidgets);
        expect(find.text('₹5355.05'), findsWidgets);

        // 2. Switch across all 4 reports in Normal View.
        await tester.tap(find.text('Product Report').first);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('reports_normal_view_scroll')), findsOneWidget);
        expect(find.byType(ThermalReceiptPreview), findsNothing);
        expect(find.text('Margherita'), findsOneWidget);
        expect(find.text('₹1840.00'), findsOneWidget);

        await tester.tap(find.text('Category Report').first);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('reports_normal_view_scroll')), findsOneWidget);
        expect(find.byType(ThermalReceiptPreview), findsNothing);
        expect(find.text('Overall Summary'), findsOneWidget);
        expect(find.text('₹1840.00'), findsWidgets);

        await tester.tap(find.text('Hourly Report').first);
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('reports_normal_view_scroll')), findsOneWidget);
        expect(find.byType(ThermalReceiptPreview), findsNothing);
        expect(find.text('Hour-by-Hour Sales Breakdown'), findsOneWidget);
        expect(find.text('12:00 - 12:59'), findsOneWidget);
        expect(find.text('Daily Totals'), findsOneWidget);

        // 3. Switch to Receipt View instantly without extra API requests.
        final reqCountBeforeToggle = requests.length;
        await tester.tap(find.byKey(const Key('reports_view_receipt_btn')));
        await tester.pumpAndSettle();
        expect(find.byType(ThermalReceiptPreview), findsOneWidget);
        expect(find.byKey(const Key('reports_normal_view_scroll')), findsNothing);
        expect(find.textContaining('HOURLY REPORT'), findsOneWidget);
        expect(requests.length, reqCountBeforeToggle);

        // 4. Switch back to Normal View instantly.
        await tester.tap(find.byKey(const Key('reports_view_normal_btn')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('reports_normal_view_scroll')), findsOneWidget);
        expect(find.byType(ThermalReceiptPreview), findsNothing);

        // 5. Switch to Receipt View, verify nothing persisted, then reopen screen -> resets to Normal View.
        await tester.tap(find.byKey(const Key('reports_view_receipt_btn')));
        await tester.pumpAndSettle();
        expect(find.byType(ThermalReceiptPreview), findsOneWidget);

        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getKeys().where((k) => k.toLowerCase().contains('view')),
          isEmpty,
        );

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: Text('OTHER_SCREEN')),
          ),
        );
        await tester.pumpAndSettle();

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: ReportsScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('reports_normal_view_scroll')), findsOneWidget);
        expect(find.byType(ThermalReceiptPreview), findsNothing);
      },
    );
  });
}
