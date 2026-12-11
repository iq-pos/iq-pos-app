import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/screens/analytics_dashboard_screen.dart';
import 'package:flutter_frontend/screens/product_analysis_screen.dart';
import 'package:flutter_frontend/screens/category_analysis_screen.dart';
import 'package:flutter_frontend/widgets/circular_percent_indicator.dart';
import 'package:flutter_frontend/widgets/product_sales_line_chart.dart';
import 'package:flutter_frontend/widgets/product_units_bar_chart.dart';

void main() {
  group('Modern Product & Category Analysis UI & API Tests', () {
    testWidgets('CircularPercentIndicator animates and renders centered percentage', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CircularPercentIndicator(
              percentage: 35.0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('35%'), findsOneWidget);
    });

    testWidgets('ProductAnalysisScreen renders 4 summary cards, Top 5 High-Value, Top 5 Most Sold (Green Bar Chart), and Low Sales', (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: ProductAnalysisScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Header
      expect(find.text('Product Analysis'), findsNWidgets(2)); // Title and Tab
      expect(find.text('Category Analysis'), findsOneWidget); // Tab
      expect(find.text('RANGE'), findsOneWidget);
      expect(find.text('Apply Filter'), findsOneWidget);

      // Verify 4 Summary Cards
      expect(find.text('MOST UNITS SOLD'), findsOneWidget);
      expect(find.text('ATTENTION NEEDED'), findsOneWidget);
      expect(find.text('TOP SALES VALUE'), findsOneWidget);
      expect(find.text('BEST PERFORMER'), findsOneWidget);

      // Verify Left Visual Card: Top 5 High-Value Products & Line Chart
      expect(find.text('Top 5 High-Value Products'), findsOneWidget);
      expect(find.text('Sales Value Trend'), findsOneWidget);
      expect(find.byType(ProductSalesLineChart), findsOneWidget);

      // Verify Right Visual Card: Top 5 Most Sold Products & Bar Chart
      expect(find.text('Top 5 Most Sold Products'), findsOneWidget);
      expect(find.byType(ProductUnitsBarChart), findsOneWidget);

      // Verify Low Sales Products section
      expect(find.text('Low Sales Products'), findsOneWidget);
    });

    testWidgets('CategoryAnalysisScreen renders 4 summary cards, Top 5 High-Value Categories, Top 5 Most Sold (Green Bar Chart), Line Chart, and Low Sales', (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CategoryAnalysisScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Header
      expect(find.text('Category Analysis'), findsNWidgets(2)); // Title and Tab
      expect(find.text('Product Analysis'), findsOneWidget); // Tab
      expect(find.text('RANGE'), findsOneWidget);
      expect(find.text('Apply Filter'), findsOneWidget);

      // Verify 4 Summary Cards
      expect(find.text('MOST UNITS SOLD'), findsOneWidget);
      expect(find.text('ATTENTION NEEDED'), findsOneWidget);
      expect(find.text('TOP SALES VALUE'), findsOneWidget);
      expect(find.text('BEST PERFORMER'), findsOneWidget);

      // Verify Left Visual Card: Top 5 High-Value Categories & Line Chart
      expect(find.text('Top 5 High-Value Categories'), findsOneWidget);
      expect(find.text('Sales Value Trend'), findsOneWidget);
      expect(find.byType(ProductSalesLineChart), findsOneWidget);

      // Verify Right Visual Card: Top 5 Most Sold Categories & Bar Chart
      expect(find.text('Top 5 Most Sold Categories'), findsOneWidget);
      expect(find.byType(ProductUnitsBarChart), findsOneWidget);

      // Verify Low Sales Categories section
      expect(find.text('Low Sales Categories'), findsOneWidget);
    });

    testWidgets('AnalyticsDashboardScreen in-place tab switching & back navigation', (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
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

      // 1. Initially in Overview
      expect(find.text('Analytics Dashboard'), findsOneWidget);
      expect(find.text('Overview'), findsOneWidget);
      expect(find.text('TOTAL ORDERS'), findsOneWidget);

      // 2. Click 'Product Analysis' tab
      await tester.tap(find.text('Product Analysis'));
      await tester.pumpAndSettle();

      // Verify main content switched to Product Analysis in-place
      expect(find.text('Top 5 High-Value Products'), findsOneWidget);
      expect(find.text('Top 5 Most Sold Products'), findsOneWidget);
      expect(find.text('Low Sales Products'), findsOneWidget);

      // 3. Click 'Category Analysis' tab
      await tester.tap(find.text('Category Analysis'));
      await tester.pumpAndSettle();

      // Verify main content switched to Category Analysis in-place
      expect(find.text('Top 5 High-Value Categories'), findsOneWidget);
      expect(find.text('Top 5 Most Sold Categories'), findsOneWidget);
      expect(find.text('Low Sales Categories'), findsOneWidget);

      // 4. Click Back button to return to Overview
      final backButton = find.byIcon(Icons.arrow_back_rounded);
      expect(backButton, findsOneWidget);
      await tester.tap(backButton);
      await tester.pumpAndSettle();

      // Verify back in Overview
      expect(find.text('Analytics Dashboard'), findsOneWidget);
      expect(find.text('TOTAL ORDERS'), findsOneWidget);
    });

    testWidgets('AnalyticsDashboardScreen View Analysis button switches content in-place', (tester) async {
      tester.view.physicalSize = const Size(1600, 1200);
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

      // Scroll to and tap 'View Analysis'
      final viewAnalysisBtn = find.text('View Analysis');
      expect(viewAnalysisBtn, findsOneWidget);
      await tester.ensureVisible(viewAnalysisBtn);
      await tester.pumpAndSettle();

      await tester.tap(viewAnalysisBtn);
      await tester.pumpAndSettle();

      // Verify content replaced in-place with ProductAnalysisScreen
      expect(find.text('Top 5 High-Value Products'), findsOneWidget);
      expect(find.text('Top 5 Most Sold Products'), findsOneWidget);
      expect(find.text('Low Sales Products'), findsOneWidget);
    });
  });
}
