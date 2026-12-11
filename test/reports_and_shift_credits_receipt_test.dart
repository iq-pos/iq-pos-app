// test/reports_and_shift_credits_receipt_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/models/cash_shift_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group("Customer Credits in ESC/POS Receipts", () {
    test("buildShiftZReportLines includes C. CREDITS and SALES SUMMARY Credits, Net Sales, and Total Collection rows", () {
      final summary = <String, dynamic>{
        'shift_number': 'SHIFT-001',
        'terminal_name': 'Main POS',
        'status': 'Closed',
        'opening_float': 500.0,
        'cash_sales': 1200.0,
        'cash_order_count': 10,
        'cash_refunds': 0.0,
        'expected_cash': 1700.0,
        'credits_sales': 150.0,
        'credits_order_count': 2,
        'z_report_revenue': {
          'gross_sales': 1500.0,
          'discount': 50.0,
          'coupons': 100.0,
          'credits': 150.0,
          'gst': 50.0,
          'net_sales': 1350.0,
          'round_off': 0.0,
          'round_up': 0.0,
          'round_down': 0.0,
          'total_collection': 1400.0,
          'coupon_breakdown': {
            'discount_items': [
              {'title': 'VIP 10%', 'amount': 100.0}
            ],
            'total_coupon_discount': 100.0,
            'promo_code_items': [],
            'total_coupon_promo_code': 0.0,
            'voucher_items': [],
            'total_coupon_voucher': 0.0,
            'total_coupons': 100.0,
          },
        },
      };

      final lines = buildShiftZReportLines(
        businessName: 'IQ Restaurant',
        summary: summary,
        includeDetailedRevenue: true,
      );

      final textDump = lines.map((l) => l.text).join('\n');

      // 1. C. CREDITS section
      expect(textDump, contains('--- CREDITS ---'));
      expect(textDump, contains('TOTAL CREDITS:'));
      expect(textDump, contains('150.00'));

      // 2. SALES SUMMARY Credits, Net Sales, Total Collection rows
      expect(textDump, isNot(contains('--- TOTAL SHIFT REVENUE ---')));
      expect(textDump, contains('--- SALES SUMMARY ---'));
      expect(textDump, contains('CREDITS:'));
      expect(textDump, contains('NET SALES:'));
      expect(textDump, contains('1350.00'));
      expect(textDump, contains('TOTAL COLLECTION:'));
      expect(textDump, contains('1400.00'));

      // 3. Other Payment Methods strictly excludes predefined/default methods (Credits, Credit Card, UPI)
      expect(textDump, isNot(contains('Credits (2 orders):')));
    });

    test("buildShiftZReportLines for Today's Report includes Credits in Detailed Revenue", () {
      final summary = <String, dynamic>{
        'is_todays_report': true,
        'shift_number': 'TODAY (2026-11-17)',
        'cash_sales': 3000.0,
        'cash_order_count': 25,
        'cash_refunds': 100.0,
        'credits_sales': 450.0,
        'credits_order_count': 3,
        'z_report_revenue': {
          'gross_sales': 4000.0,
          'discount': 200.0,
          'coupons': 150.0,
          'credits': 450.0,
          'gst': 100.0,
          'net_sales': 3100.0,
          'round_off': 0.0,
          'round_up': 0.0,
          'round_down': 0.0,
          'total_shift_revenue': 3100.0,
          'total_collection': 3100.0,
        },
      };

      final lines = buildShiftZReportLines(
        businessName: 'IQ Restaurant',
        summary: summary,
        includeDetailedRevenue: true,
        isTodaysReport: true,
      );

      final textDump = lines.map((l) => l.text).join('\n');
      expect(textDump, contains('--- CREDITS ---'));
      expect(textDump, contains('TOTAL CREDITS:'));
      expect(textDump, contains('450.00'));
      expect(textDump, contains('CREDITS:'));
    });

    test("buildHourlyReportLines formats Credits in each hour and in Daily Totals", () {
      final hours = [
        {
          'hour': 12,
          'label': '12:00 - 13:00',
          'order_count': 5,
          'gross_sales': 500.0,
          'gst': 25.0,
          'discount': 10.0,
          'coupon': 15.0,
          'credits': 80.0,
          'net_sales': 450.0,
        },
        {
          'hour': 13,
          'label': '13:00 - 14:00',
          'order_count': 3,
          'gross_sales': 300.0,
          'gst': 15.0,
          'discount': 0.0,
          'coupon': 0.0,
          'credits': 50.0,
          'net_sales': 285.0,
        },
      ];

      final summary = {
        'total_orders': 8,
        'gross_sales': 800.0,
        'gst': 40.0,
        'discount': 10.0,
        'coupon': 15.0,
        'credits': 130.0,
        'net_sales': 735.0,
      };

      final lines = buildHourlyReportLines(
        businessName: 'IQ Restaurant',
        targetDate: '2026-11-17',
        hours: hours,
        summary: summary,
      );

      final textDump = lines.map((l) => l.text).join('\n');

      // Check hourly credits lines
      expect(textDump, contains('Credits:'));
      expect(textDump, contains('80.00'));
      expect(textDump, contains('50.00'));

      // Check daily totals credits line
      expect(textDump, contains('--- DAILY TOTALS ---'));
      expect(textDump, contains('Total Credits:'));
      expect(textDump, contains('130.00'));
    });

    test("buildDailyConsolidatedReport includes Total Credits Sales", () {
      final summary = {
        'total_shifts': 2,
        'total_opening_float': 500.0,
        'total_cash_sales': 1000.0,
        'total_cash_refunds': 0.0,
        'total_card_sales': 200.0,
        'total_upi_sales': 150.0,
        'total_credits_sales': 350.0,
        'total_other_sales': 0.0,
        'total_expected_cash': 1500.0,
        'total_actual_cash': 1500.0,
        'total_discrepancy': 0.0,
      };

      final bytes = buildDailyConsolidatedReport(
        businessName: 'IQ Restaurant',
        targetDate: '2026-11-17',
        summary: summary,
        shifts: [],
      );

      final textDump = String.fromCharCodes(bytes);
      expect(textDump, contains('Total Credits Sales:'));
      expect(textDump, contains('350.00'));
    });
  });

  group("CashShiftModel Credits serialization", () {
    test("CashShiftModel parses and exports credits correctly", () {
      final json = {
        'id': 101,
        'shift_number': 'SHIFT-101',
        'business_id': '100',
        'terminal_id': 1,
        'terminal_name': 'Terminal 1',
        'terminal_type': 'Primary',
        'opened_by_user_id': 1,
        'opened_by_username': 'Admin',
        'status': 'Closed',
        'opened_at': '2026-11-17T09:00:00Z',
        'opening_float': 1000.0,
        'total_cash_sales': 2000.0,
        'total_credits_sales': 320.0,
        'credits_order_count': 4,
        'expected_cash': 3000.0,
      };

      final model = CashShiftModel.fromJson(json);
      expect(model.totalCreditsSales, 320.0);
      expect(model.liveCreditsOrderCount, 4);

      final out = model.toJson();
      expect(out['total_credits_sales'], 320.0);
      expect(out['credits'], 320.0);
      expect(out['credits_order_count'], 4);
    });
  });
}
