import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/cash_shift_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/screens/cash_shifts_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CashShiftModel Round-Off Deserialization', () {
    test('Correctly parses round_off, round_up, round_down, total_shift_revenue, total_collection', () {
      final json = {
        'id': 101,
        'business_id': '100',
        'shift_number': 'SHIFT-20261114-001',
        'terminal_id': 1,
        'terminal_name': 'Main POS',
        'terminal_type': 'Primary',
        'opened_by': 1,
        'opened_by_username': 'cashier',
        'opened_at': '2026-11-14T08:00:00.000Z',
        'status': 'Closed',
        'opening_float': 500.0,
        'expected_cash': 1200.0,
        'actual_cash': 1200.0,
        'discrepancy': 0.0,
        'round_off': 0.05,
        'round_up': 0.15,
        'round_down': -0.10,
        'total_collection': 700.05,
        'z_report_revenue': {
          'gross_sales': 800.0,
          'discount': 50.0,
          'coupons': 50.0,
          'gst': 0.0,
          'net_sales': 700.0,
          'round_off': 0.05,
          'round_up': 0.15,
          'round_down': -0.10,
          'total_collection': 700.05,
        },
      };

      final shift = CashShiftModel.fromJson(json);
      expect(shift.roundOff, 0.05);
      expect(shift.roundUp, 0.15);
      expect(shift.roundDown, -0.10);
      expect(shift.zReportNetSales, 700.0);
      expect(shift.zReportTotalCollection, 700.05);
      expect(shift.totalCollection, 700.05);
      expect(shift.zReportRevenue, isNotNull);
      expect(shift.zReportRevenue!['round_off'], 0.05);
    });
  });

  group('ESC/POS Print Lines Round-Off Display Order', () {
    test('buildShiftZReportLines strictly maintains order: Round Off, Round Up, Round Down, Net Sales, Total Collection', () {
      final summary = {
        'shift_number': 'SHIFT-001',
        'opened_by': 'Admin',
        'opened_at': '2026-11-14T08:00:00Z',
        'closed_at': '2026-11-14T16:00:00Z',
        'status': 'Closed',
        'opening_float': 500.0,
        'total_cash_in': 0.0,
        'total_cash_out': 0.0,
        'cash_sales': 500.0,
        'card_sales': 200.0,
        'upi_sales': 100.0,
        'other_sales': 0.0,
        'expected_cash': 1000.0,
        'actual_cash': 1000.0,
        'discrepancy': 0.0,
        'z_report_revenue': {
          'gross_sales': 800.0,
          'discount': 0.0,
          'coupons': 0.0,
          'gst': 40.0,
          'net_sales': 800.0,
          'round_off': 0.05,
          'round_up': 0.10,
          'round_down': -0.05,
          'total_collection': 840.05,
        },
      };

      final lines = buildShiftZReportLines(
        businessName: 'Test Restaurant',
        summary: summary,
        includeDetailedRevenue: true,
      );
      final textLines = lines.map((l) => l.text).toList();

      final roundOffIdx = textLines.indexWhere((l) => l.contains('ROUND OFF:'));
      final roundUpIdx = textLines.indexWhere((l) => l.contains('ROUND UP:'));
      final roundDownIdx = textLines.indexWhere((l) => l.contains('ROUND DOWN:'));
      final totalRevIdx = textLines.indexWhere((l) => l.contains('TOTAL SHIFT REVENUE'));
      final netSalesIdx = textLines.indexWhere((l) => l.contains('NET SALES:'));
      final totalCollIdx = textLines.indexWhere((l) => l.contains('TOTAL COLLECTION:'));

      expect(roundOffIdx, isNonNegative, reason: 'ROUND OFF must be present');
      expect(roundUpIdx, isNonNegative, reason: 'ROUND UP must be present');
      expect(roundDownIdx, isNonNegative, reason: 'ROUND DOWN must be present');
      expect(totalRevIdx, equals(-1), reason: 'TOTAL SHIFT REVENUE must be removed');
      expect(netSalesIdx, isNonNegative, reason: 'NET SALES must be present');
      expect(totalCollIdx, isNonNegative, reason: 'TOTAL COLLECTION must be present');
      expect(textLines[netSalesIdx], contains('800.00'));
      expect(textLines[totalCollIdx], contains('840.05'));

      // Strict sequential order
      expect(roundOffIdx < roundUpIdx, isTrue, reason: '1. Round Off < 2. Round Up');
      expect(roundUpIdx < roundDownIdx, isTrue, reason: '2. Round Up < 3. Round Down');
      expect(roundDownIdx < netSalesIdx, isTrue, reason: '3. Round Down < 4. Net Sales');
      expect(netSalesIdx < totalCollIdx, isTrue, reason: '4. Net Sales < 5. Total Collection');
    });

    test('buildDailyConsolidatedReport strictly maintains order: Round Off, Round Up, Round Down, Net Sales, Total Collection', () {
      final summary = {
        'total_opening_float': 1000.0,
        'total_cash_in': 0.0,
        'total_cash_out': 0.0,
        'total_cash_sales': 1200.0,
        'total_card_sales': 500.0,
        'total_upi_sales': 400.0,
        'total_other_sales': 0.0,
        'total_gross_sales': 2100.0,
        'total_refunds': 0.0,
        'total_expected_cash': 2200.0,
        'total_actual_cash': 2200.0,
        'total_discrepancy': 0.0,
        'round_off': -0.05,
        'round_up': 0.10,
        'round_down': -0.15,
        'total_collection': 2099.95,
        'z_report_revenue': {
          'gross_sales': 2000.0,
          'discount': 0.0,
          'coupons': 0.0,
          'gst': 100.0,
          'net_sales': 2000.0,
          'round_off': -0.05,
          'round_up': 0.10,
          'round_down': -0.15,
          'total_collection': 2099.95,
        },
      };

      final bytes = buildDailyConsolidatedReport(
        businessName: 'Test Restaurant',
        targetDate: '2026-11-14',
        summary: summary,
        shifts: [],
      );
      final rawText = utf8.decode(bytes, allowMalformed: true);

      final roundOffIdx = rawText.indexOf('Round Off:');
      final roundUpIdx = rawText.indexOf('Round Up:');
      final roundDownIdx = rawText.indexOf('Round Down:');
      final totalRevIdx = rawText.indexOf('TOTAL SHIFT REVENUE');
      final totalShiftLineIdx = rawText.indexOf('Total Shift Revenue:');
      final netSalesIdx = rawText.indexOf('Net Sales:');
      final totalCollIdx = rawText.indexOf('Total Collection:');

      expect(roundOffIdx, isNonNegative, reason: 'Round Off must be present');
      expect(roundUpIdx, isNonNegative, reason: 'Round Up must be present');
      expect(roundDownIdx, isNonNegative, reason: 'Round Down must be present');
      expect(totalRevIdx, equals(-1), reason: 'TOTAL SHIFT REVENUE must be removed');
      expect(totalShiftLineIdx, equals(-1), reason: 'Total Shift Revenue must be removed');
      expect(netSalesIdx, isNonNegative, reason: 'Net Sales must be present');
      expect(totalCollIdx, isNonNegative, reason: 'Total Collection must be present');
      expect(rawText, contains('2000.00'));
      expect(rawText, contains('2099.95'));

      // Strict sequential order
      expect(roundOffIdx < roundUpIdx, isTrue, reason: '1. Round Off < 2. Round Up');
      expect(roundUpIdx < roundDownIdx, isTrue, reason: '2. Round Up < 3. Round Down');
      expect(roundDownIdx < netSalesIdx, isTrue, reason: '3. Round Down < 4. Net Sales');
      expect(netSalesIdx < totalCollIdx, isTrue, reason: '4. Net Sales < 5. Total Collection');
    });
    test('buildShiftZReportLines for Today\'s Report in Reports Screen strictly maintains order: Round Off, Round Up, Round Down, Net Sales, Total Collection', () {
      final todaysSummary = {
        'shift_id': null,
        'shift_number': 'TODAY (2026-11-14)',
        'terminal_name': 'All Terminals',
        'terminal_type': 'All',
        'status': 'Closed',
        'opened_at': '2026-11-14 00:00:00',
        'closed_at': '2026-11-14 23:59:59',
        'opened_by': 'All Staff',
        'closed_by': 'All Staff',
        'opening_float': 1000.0,
        'cash_in': 0.0,
        'cash_out': 0.0,
        'cash_sales': 3000.0,
        'card_sales': 1000.0,
        'upi_sales': 500.0,
        'other_sales': 0.0,
        'gross_sales': 4500.0,
        'net_sales': 4500.0,
        'expected_cash': 4000.0,
        'actual_cash': 4000.0,
        'discrepancy': 0.0,
        'round_off': 0.07,
        'round_up': 0.15,
        'round_down': -0.08,
        'total_collection': 4300.07,
        'z_report_revenue': {
          'gross_sales': 4500.0,
          'discount': 100.0,
          'coupons': 100.0,
          'gst': 0.0,
          'net_sales': 4300.0,
          'round_off': 0.07,
          'round_up': 0.15,
          'round_down': -0.08,
          'total_collection': 4300.07,
        },
      };

      final lines = buildShiftZReportLines(
        businessName: 'IQ Restaurant',
        summary: todaysSummary,
        includeDetailedRevenue: true,
        isTodaysReport: true,
      );
      final textLines = lines.map((l) => l.text).toList();

      final roundOffIdx = textLines.indexWhere((l) => l.contains('ROUND OFF:'));
      final roundUpIdx = textLines.indexWhere((l) => l.contains('ROUND UP:'));
      final roundDownIdx = textLines.indexWhere((l) => l.contains('ROUND DOWN:'));
      final totalRevIdx = textLines.indexWhere((l) => l.contains('TOTAL SHIFT REVENUE:'));
      final netSalesIdx = textLines.indexWhere((l) => l.contains('NET SALES:'));
      final totalCollIdx = textLines.indexWhere((l) => l.contains('TOTAL COLLECTION:'));

      expect(roundOffIdx, isNonNegative, reason: 'ROUND OFF must be present in Today\'s Report');
      expect(roundUpIdx, isNonNegative, reason: 'ROUND UP must be present in Today\'s Report');
      expect(roundDownIdx, isNonNegative, reason: 'ROUND DOWN must be present in Today\'s Report');
      expect(totalRevIdx, equals(-1), reason: 'TOTAL SHIFT REVENUE must not be present in Today\'s Report');
      expect(netSalesIdx, isNonNegative, reason: 'NET SALES must be present in Today\'s Report');
      expect(totalCollIdx, isNonNegative, reason: 'TOTAL COLLECTION must be present in Today\'s Report');

      // Strict sequential order
      expect(roundOffIdx < roundUpIdx, isTrue, reason: '1. Round Off < 2. Round Up');
      expect(roundUpIdx < roundDownIdx, isTrue, reason: '2. Round Up < 3. Round Down');
      expect(roundDownIdx < netSalesIdx, isTrue, reason: '3. Round Down < 4. Net Sales');
      expect(netSalesIdx < totalCollIdx, isTrue, reason: '4. Net Sales < 5. Total Collection');
    });
  });

  group('Cash Shifts Screen Widget Tests for Round-Off Sections', () {
    testWidgets('Renders CashShiftsScreen and validates tab structure', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CashShiftsScreen(),
          ),
        ),
      );
      await tester.pump();

      // Verify 3 tabs are present: Shift History, Daily Consolidated Report, Terminal Shift Report
      expect(find.text('Shift History'), findsOneWidget);
      expect(find.text('Daily Consolidated Report'), findsOneWidget);
      expect(find.text('Terminal Shift Report'), findsOneWidget);
    });
  });
}
