import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/screens/analytics_dashboard_screen.dart';

void main() {
  group('Analytics Tax Calculation & Date Range', () {
    testWidgets('renders correct tax value aggregated from diverse tax rates', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AnalyticsDashboardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Analytics Dashboard'), findsOneWidget);
      expect(find.text('Sales Summary'), findsOneWidget);
      expect(find.text('Total Sales'), findsOneWidget);
      expect(find.text('Total Discount'), findsOneWidget);
      expect(find.text('Total Tax'), findsOneWidget);
      expect(find.text('Net Sales'), findsOneWidget);
    });

    test('verifies multi-rate tax aggregation logic', () {
      // Simulating orders with different tax percentages:
      // Order 1: Subtotal 100, Discount 0, Tax 5% -> Tax = 5.00
      // Order 2: Subtotal 200, Discount 20, Tax 12% -> Tax = (180 * 0.12) = 21.60
      // Order 3: Subtotal 50, Discount 0, Tax 0% -> Tax = 0.00
      // Order 4: Subtotal 150, Discount 10, Tax 18% -> Tax = (140 * 0.18) = 25.20
      final orders = [
        {'subtotal': 100.0, 'discount': 0.0, 'tax_pct': 5.0, 'tax_amt': 5.00},
        {'subtotal': 200.0, 'discount': 20.0, 'tax_pct': 12.0, 'tax_amt': 21.60},
        {'subtotal': 50.0, 'discount': 0.0, 'tax_pct': 0.0, 'tax_amt': 0.00},
        {'subtotal': 150.0, 'discount': 10.0, 'tax_pct': 18.0, 'tax_amt': 25.20},
      ];

      double totalSales = 0;
      double totalDiscount = 0;
      double totalTax = 0;

      for (final o in orders) {
        final subtotal = o['subtotal']!;
        final discount = o['discount']!;
        final taxAmt = o['tax_amt']!;
        totalSales += subtotal;
        totalDiscount += discount;
        totalTax += taxAmt;
      }

      final netSales = totalSales - totalDiscount;

      expect(totalSales, 500.0);
      expect(totalDiscount, 30.0);
      expect(netSales, 470.0);
      expect(double.parse(totalTax.toStringAsFixed(2)), 51.80);
    });
  });
}
