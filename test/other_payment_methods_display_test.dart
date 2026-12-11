import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';

void main() {
  group('Other Payment Methods Section Tests (Cash Register Shift & Reports screens)', () {
    test('Default payment methods (UPI, Credit Card, Credits, Cash) are NOT displayed under OTHER PAYMENT METHODS', () {
      final summary = {
        'shift_number': 'SHIFT-101',
        'terminal_name': 'Main Counter',
        'terminal_type': 'Primary',
        'status': 'Closed',
        'opening_float': 500.0,
        'cash_sales': 1200.0,
        'cash_order_count': 10,
        'card_sales': 450.0,
        'card_order_count': 3,
        'upi_sales': 650.0,
        'upi_order_count': 5,
        'credits_sales': 200.0,
        'credits_order_count': 2,
        'other_sales': 0.0,
        'other_order_count': 0,
        'payment_breakdown': [
          {'payment_method': 'Cash', 'order_count': 10, 'total_amount': 1200.0},
          {'payment_method': 'Credit Card', 'order_count': 3, 'total_amount': 450.0},
          {'payment_method': 'UPI', 'order_count': 5, 'total_amount': 650.0},
          {'payment_method': 'Credits', 'order_count': 2, 'total_amount': 200.0},
        ],
      };

      final lines = buildShiftZReportLines(
        businessName: 'IQ Restaurant POS',
        summary: summary,
        includeDetailedRevenue: false,
      );

      final textDump = lines.map((l) => l.text).join('\n');
      final textLines = lines.map((l) => l.text).toList();

      final otherMethodsIndex = textLines.indexWhere((t) => t.contains('--- OTHER PAYMENT METHODS ---'));
      final totalRefundsIndex = textLines.indexWhere((t) => t.contains('--- TOTAL REFUNDS ---'));

      expect(otherMethodsIndex, isNot(-1), reason: 'Must contain OTHER PAYMENT METHODS section');
      expect(totalRefundsIndex, isNot(-1), reason: 'Must contain TOTAL REFUNDS section');

      // Extract the lines strictly within the OTHER PAYMENT METHODS section
      final otherSectionLines = textLines.sublist(otherMethodsIndex + 1, totalRefundsIndex);
      final otherSectionText = otherSectionLines.join('\n');

      // Predefined / default methods must NOT be in the OTHER PAYMENT METHODS section
      expect(otherSectionText, isNot(contains('Credit Card')));
      expect(otherSectionText, isNot(contains('UPI')));
      expect(otherSectionText, isNot(contains('QR Pay')));
      expect(otherSectionText, isNot(contains('Credits')));
      expect(otherSectionText, isNot(contains('Cash')));

      // When no additional admin-created payment methods exist, "None" should be displayed
      expect(otherSectionText, contains('None'));
    });

    test('Only additional payment methods created from Admin Panel appear under OTHER PAYMENT METHODS', () {
      final summary = {
        'shift_number': 'SHIFT-102',
        'terminal_name': 'Main Counter',
        'terminal_type': 'Primary',
        'status': 'Closed',
        'cash_sales': 800.0,
        'cash_order_count': 6,
        'card_sales': 300.0,
        'card_order_count': 2,
        'upi_sales': 400.0,
        'upi_order_count': 3,
        'payment_breakdown': [
          {'payment_method': 'Cash', 'order_count': 6, 'total_amount': 800.0},
          {'payment_method': 'Credit Card', 'order_count': 2, 'total_amount': 300.0},
          {'payment_method': 'UPI', 'order_count': 3, 'total_amount': 400.0},
          {'payment_method': 'Google Pay', 'order_count': 4, 'total_amount': 520.0},
          {'payment_method': 'Phone Pe', 'order_count': 2, 'total_amount': 280.0},
          {'payment_method': 'Swiggy', 'order_count': 1, 'total_amount': 150.0},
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

      final otherSectionLines = textLines.sublist(otherMethodsIndex + 1, totalRefundsIndex);
      final otherSectionText = otherSectionLines.join('\n');

      // Admin-created custom methods MUST be displayed
      expect(otherSectionText, contains('Google Pay (4 orders):'));
      expect(otherSectionText, contains('520.00'));
      expect(otherSectionText, contains('Phone Pe (2 orders):'));
      expect(otherSectionText, contains('280.00'));
      expect(otherSectionText, contains('Swiggy (1 orders):'));
      expect(otherSectionText, contains('150.00'));

      // Predefined / default methods must NOT be displayed under OTHER PAYMENT METHODS
      expect(otherSectionText, isNot(contains('Credit Card')));
      expect(otherSectionText, isNot(contains('UPI')));
      expect(otherSectionText, isNot(contains('Cash')));
    });

    test('Consistent behavior for Today\'s Report in Reports Screen (isTodaysReport: true)', () {
      final summary = {
        'shift_number': 'TODAY (2026-11-20)',
        'cash_sales': 2500.0,
        'cash_order_count': 20,
        'card_sales': 800.0,
        'card_order_count': 5,
        'upi_sales': 900.0,
        'upi_order_count': 7,
        'payment_breakdown': [
          {'payment_method': 'Cash', 'order_count': 20, 'total_amount': 2500.0},
          {'payment_method': 'Card', 'order_count': 5, 'total_amount': 800.0},
          {'payment_method': 'UPI / QR Pay', 'order_count': 7, 'total_amount': 900.0},
          {'payment_method': 'Zomato', 'order_count': 3, 'total_amount': 640.0},
          {'payment_method': 'Paytm', 'order_count': 2, 'total_amount': 310.0},
        ],
      };

      final lines = buildShiftZReportLines(
        businessName: 'IQ Restaurant POS',
        summary: summary,
        includeDetailedRevenue: true,
        isTodaysReport: true,
      );

      final textLines = lines.map((l) => l.text).toList();
      final otherMethodsIndex = textLines.indexWhere((t) => t.contains('--- OTHER PAYMENT METHODS ---'));
      final totalRefundsIndex = textLines.indexWhere((t) => t.contains('--- TOTAL REFUNDS ---'));

      final otherSectionLines = textLines.sublist(otherMethodsIndex + 1, totalRefundsIndex);
      final otherSectionText = otherSectionLines.join('\n');

      // Admin-created custom methods MUST be displayed
      expect(otherSectionText, contains('Zomato (3 orders):'));
      expect(otherSectionText, contains('640.00'));
      expect(otherSectionText, contains('Paytm (2 orders):'));
      expect(otherSectionText, contains('310.00'));

      // Default methods must NOT appear in Other Payment Methods
      expect(otherSectionText, isNot(contains('Card')));
      expect(otherSectionText, isNot(contains('UPI')));
      expect(otherSectionText, isNot(contains('Cash')));
    });
  });
}
