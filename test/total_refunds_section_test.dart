import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/models/cash_shift_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';

void main() {
  group('ShiftRefundBreakdownItem Model Tests', () {
    test('parses json correctly with order count and amounts', () {
      final json = {
        'payment_method': 'Cash',
        'refunded_order_count': 3,
        'refund_count': 4,
        'total_amount': 250.50,
      };

      final item = ShiftRefundBreakdownItem.fromJson(json);
      expect(item.paymentMethod, 'Cash');
      expect(item.refundedOrderCount, 3);
      expect(item.refundCount, 4);
      expect(item.totalAmount, 250.50);

      final exported = item.toJson();
      expect(exported['payment_method'], 'Cash');
      expect(exported['refunded_order_count'], 3);
      expect(exported['total_amount'], 250.50);
    });

    test('CashShiftModel parses totalRefundedOrders and refundBreakdown', () {
      final json = {
        'id': 101,
        'shift_number': 'SHIFT-101',
        'business_id': '100',
        'terminal_id': 1,
        'terminal_name': 'Main Counter',
        'terminal_type': 'Primary',
        'opened_by_user_id': 1,
        'opened_by_username': 'Admin',
        'status': 'Open',
        'opened_at': '2026-11-19T10:00:00.000Z',
        'opening_float': 500.0,
        'expected_cash': 700.0,
        'total_refunded_orders': 4,
        'refund_breakdown': [
          {
            'payment_method': 'Cash',
            'refunded_order_count': 2,
            'refund_count': 2,
            'total_amount': 150.0,
          },
          {
            'payment_method': 'UPI',
            'refunded_order_count': 2,
            'refund_count': 2,
            'total_amount': 85.0,
          },
        ],
      };

      final shift = CashShiftModel.fromJson(json);
      expect(shift.totalRefundedOrders, 4);
      expect(shift.refundBreakdown.length, 2);
      expect(shift.refundBreakdown[0].paymentMethod, 'Cash');
      expect(shift.refundBreakdown[0].refundedOrderCount, 2);
      expect(shift.refundBreakdown[0].totalAmount, 150.0);
      expect(shift.refundBreakdown[1].paymentMethod, 'UPI');
      expect(shift.refundBreakdown[1].refundedOrderCount, 2);
      expect(shift.refundBreakdown[1].totalAmount, 85.0);

      final outJson = shift.toJson();
      expect(outJson['total_refunded_orders'], 4);
      expect((outJson['refund_breakdown'] as List).length, 2);
    });
  });

  group('ESC/POS Shift Z-Report Lines Total Refunds Section Tests', () {
    test('buildShiftZReportLines outputs --- TOTAL REFUNDS --- strictly below --- OTHER PAYMENT METHODS ---', () {
      final summary = {
        'shift_number': 'SHIFT-101',
        'terminal_name': 'Main Counter',
        'terminal_type': 'Primary',
        'is_terminal_report': false,
        'status': 'Closed',
        'opened_at': '2026-11-19T09:00:00.000Z',
        'closed_at': '2026-11-19T17:00:00.000Z',
        'opened_by': 'Admin',
        'closed_by': 'Admin',
        'opening_float': 500.0,
        'cash_in': 0.0,
        'cash_out': 0.0,
        'cash_sales': 1200.0,
        'cash_order_count': 10,
        'cash_refunds': 100.0,
        'cash_refund_count': 1,
        'non_cash_refunds': 150.0,
        'non_cash_refund_count': 2,
        'total_refunds': 250.0,
        'card_sales': 400.0,
        'card_order_count': 4,
        'upi_sales': 350.0,
        'upi_order_count': 3,
        'credits_sales': 0.0,
        'credits_order_count': 0,
        'other_sales': 0.0,
        'other_order_count': 0,
        'gross_sales': 1950.0,
        'net_sales': 1700.0,
        'expected_cash': 1600.0,
        'actual_cash': 1600.0,
        'total_refunded_orders': 3,
        'refund_breakdown': [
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
        ],
      };

      final lines = buildShiftZReportLines(
        businessName: 'IQ Restaurant POS',
        summary: summary,
        includeDetailedRevenue: false,
      );

      final textLines = lines.map((l) => l.text).toList();

      final otherMethodsIndex = textLines.indexWhere((t) => t.contains('--- OTHER PAYMENT METHODS ---'));
      final totalRefundsIndex = textLines.indexWhere((t) => t.contains('--- TOTAL REFUNDS ---'));

      expect(otherMethodsIndex, isNot(-1), reason: 'Must contain OTHER PAYMENT METHODS section');
      expect(totalRefundsIndex, isNot(-1), reason: 'Must contain TOTAL REFUNDS section');
      expect(
        totalRefundsIndex,
        greaterThan(otherMethodsIndex),
        reason: 'TOTAL REFUNDS must be displayed below OTHER PAYMENT METHODS',
      );

      // Verify Total Refunded Orders is displayed
      final refundedOrdersLine = textLines.firstWhere(
        (t) => t.contains('Total Refunded Orders:'),
        orElse: () => '',
      );
      expect(refundedOrdersLine, contains('3'));

      // Verify payment types with order count and refund amounts
      final cashRefundLine = textLines.firstWhere(
        (t) => t.contains('Cash (1 orders):'),
        orElse: () => '',
      );
      expect(cashRefundLine, contains('100.00'));

      final gpayRefundLine = textLines.firstWhere(
        (t) => t.contains('Google Pay (2 orders):'),
        orElse: () => '',
      );
      expect(gpayRefundLine, contains('150.00'));

      // Verify Total Refund Amount is displayed
      final totalRefundAmtLine = textLines.firstWhere(
        (t) => t.contains('Total Refund Amount:'),
        orElse: () => '',
      );
      expect(totalRefundAmtLine, contains('250.00'));
    });

    test('buildShiftZReportLines outputs No refunds recorded when 0 refunds', () {
      final summary = {
        'shift_number': 'SHIFT-102',
        'terminal_name': 'Main Counter',
        'is_terminal_report': false,
        'status': 'Open',
        'opened_at': '2026-11-19T09:00:00.000Z',
        'opened_by': 'Admin',
        'opening_float': 500.0,
        'cash_sales': 500.0,
        'total_refunds': 0.0,
        'total_refunded_orders': 0,
        'refund_breakdown': <Map<String, dynamic>>[],
      };

      final lines = buildShiftZReportLines(
        businessName: 'IQ Restaurant POS',
        summary: summary,
        includeDetailedRevenue: false,
      );

      final textLines = lines.map((l) => l.text).toList();
      final totalRefundsIndex = textLines.indexWhere((t) => t.contains('--- TOTAL REFUNDS ---'));
      expect(totalRefundsIndex, isNot(-1));

      final noRefundsLine = textLines.any((t) => t.contains('No refunds recorded'));
      expect(noRefundsLine, isTrue);
    });

    test("buildShiftZReportLines for Today's Report omits payment order count in TOTAL REFUNDS while keeping Total Refunded Orders", () {
      final summary = {
        'shift_number': 'TODAY-2026-11-28',
        'is_todays_report': true,
        'terminal_name': 'All Terminals',
        'status': 'Closed',
        'cash_sales': 1200.0,
        'cash_order_count': 10,
        'cash_refunds': 100.0,
        'cash_refund_count': 1,
        'non_cash_refunds': 150.0,
        'non_cash_refund_count': 2,
        'total_refunds': 250.0,
        'total_refunded_orders': 3,
        'refund_breakdown': [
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
        ],
      };

      final lines = buildShiftZReportLines(
        businessName: 'IQ Restaurant POS',
        summary: summary,
        includeDetailedRevenue: true,
        isTodaysReport: true,
      );
      final textLines = lines.map((l) => l.text).toList();
      final totalRefundsIndex = textLines.indexWhere((t) => t.contains('--- TOTAL REFUNDS ---'));
      expect(totalRefundsIndex, isNot(-1));

      final refundSectionText = textLines.sublist(totalRefundsIndex).join('\n');
      expect(refundSectionText, contains('Total Refunded Orders:'));
      expect(refundSectionText, contains('3'));
      expect(refundSectionText, contains('Cash:'));
      expect(refundSectionText, contains('Rs 100.00'));
      expect(refundSectionText, contains('Google Pay:'));
      expect(refundSectionText, contains('Rs 150.00'));
      expect(refundSectionText, contains('Total Refund Amount:'));
      expect(refundSectionText, contains('Rs 250.00'));
      expect(refundSectionText, isNot(contains('(1 orders)')));
      expect(refundSectionText, isNot(contains('(2 orders)')));

      // Fallback branch when refund_breakdown is omitted
      final fallbackSummary = Map<String, dynamic>.from(summary)
        ..remove('refund_breakdown');
      final fallbackLines = buildShiftZReportLines(
        businessName: 'IQ Restaurant POS',
        summary: fallbackSummary,
        includeDetailedRevenue: true,
        isTodaysReport: true,
      ).map((l) => l.text).toList();
      final fbIdx = fallbackLines.indexWhere((t) => t.contains('--- TOTAL REFUNDS ---'));
      final fbSection = fallbackLines.sublist(fbIdx).join('\n');
      expect(fbSection, contains('Cash:'));
      expect(fbSection, contains('Non-Cash:'));
      expect(fbSection, isNot(contains('(1 orders)')));
      expect(fbSection, isNot(contains('(2 orders)')));
    });
  });
}
