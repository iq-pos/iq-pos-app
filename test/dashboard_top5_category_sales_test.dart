import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:flutter_frontend/models/dashboard_model.dart';
import 'package:flutter_frontend/widgets/category_donut_chart.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CategorySalesData.toTopCategories', () {
    test('sorts categories in descending order based on sales amount and limits to Top 5', () {
      final inputCategories = [
        const CategorySalesShare(categoryId: 1, categoryName: 'Desserts', salesAmount: 300.0),
        const CategorySalesShare(categoryId: 2, categoryName: 'Beverages', salesAmount: 1500.0),
        const CategorySalesShare(categoryId: 3, categoryName: 'Snacks', salesAmount: 100.0),
        const CategorySalesShare(categoryId: 4, categoryName: 'Main Course', salesAmount: 2500.0),
        const CategorySalesShare(categoryId: 5, categoryName: 'Salads', salesAmount: 400.0),
        const CategorySalesShare(categoryId: 6, categoryName: 'Appetizers', salesAmount: 800.0),
        const CategorySalesShare(categoryId: 7, categoryName: 'Sides', salesAmount: 200.0),
        const CategorySalesShare(categoryId: 8, categoryName: 'Combos', salesAmount: 600.0),
      ];

      final data = CategorySalesData(
        date: '2026-11-14',
        totalSales: 6400.0,
        categories: inputCategories,
      );

      final top5Data = data.toTopCategories(5);

      expect(top5Data.categories.length, equals(5));

      // Check descending sort order
      expect(top5Data.categories[0].categoryName, equals('Main Course'));
      expect(top5Data.categories[0].salesAmount, equals(2500.0));

      expect(top5Data.categories[1].categoryName, equals('Beverages'));
      expect(top5Data.categories[1].salesAmount, equals(1500.0));

      expect(top5Data.categories[2].categoryName, equals('Appetizers'));
      expect(top5Data.categories[2].salesAmount, equals(800.0));

      expect(top5Data.categories[3].categoryName, equals('Combos'));
      expect(top5Data.categories[3].salesAmount, equals(600.0));

      expect(top5Data.categories[4].categoryName, equals('Salads'));
      expect(top5Data.categories[4].salesAmount, equals(400.0));

      // Excluded categories (ranks 6, 7, 8)
      final names = top5Data.categories.map((c) => c.categoryName).toList();
      expect(names.contains('Desserts'), isFalse);
      expect(names.contains('Sides'), isFalse);
      expect(names.contains('Snacks'), isFalse);
    });

    test('handles fewer than 5 categories cleanly without error', () {
      final inputCategories = [
        const CategorySalesShare(categoryId: 1, categoryName: 'Beverages', salesAmount: 500.0),
        const CategorySalesShare(categoryId: 2, categoryName: 'Main Course', salesAmount: 1200.0),
      ];

      final data = CategorySalesData(
        date: '2026-11-14',
        totalSales: 1700.0,
        categories: inputCategories,
      );

      final topData = data.toTopCategories(5);

      expect(topData.categories.length, equals(2));
      expect(topData.categories[0].categoryName, equals('Main Course'));
      expect(topData.categories[1].categoryName, equals('Beverages'));
    });

    test('handles empty categories list', () {
      const data = CategorySalesData(
        date: '2026-11-14',
        totalSales: 0.0,
        categories: [],
      );

      final topData = data.toTopCategories(5);
      expect(topData.categories, isEmpty);
      expect(topData.isEmpty, isTrue);
    });
  });

  group('CategoryDonutChart Top 5 Rendering', () {
    testWidgets('renders only top 5 categories in legend and excludes remaining categories', (tester) async {
      final inputCategories = [
        const CategorySalesShare(categoryId: 1, categoryName: 'Desserts', salesAmount: 300.0, percentage: 4.7),
        const CategorySalesShare(categoryId: 2, categoryName: 'Beverages', salesAmount: 1500.0, percentage: 23.4),
        const CategorySalesShare(categoryId: 3, categoryName: 'Snacks', salesAmount: 100.0, percentage: 1.6),
        const CategorySalesShare(categoryId: 4, categoryName: 'Main Course', salesAmount: 2500.0, percentage: 39.1),
        const CategorySalesShare(categoryId: 5, categoryName: 'Salads', salesAmount: 400.0, percentage: 6.3),
        const CategorySalesShare(categoryId: 6, categoryName: 'Appetizers', salesAmount: 800.0, percentage: 12.5),
        const CategorySalesShare(categoryId: 7, categoryName: 'Sides', salesAmount: 200.0, percentage: 3.1),
        const CategorySalesShare(categoryId: 8, categoryName: 'Combos', salesAmount: 600.0, percentage: 9.4),
      ];

      final data = CategorySalesData(
        date: '2026-11-14',
        totalSales: 6400.0,
        categories: inputCategories,
      );

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CategoryDonutChart(data: data),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Top 5 categories must be displayed
      expect(find.text('Main Course'), findsOneWidget);
      expect(find.text('Beverages'), findsOneWidget);
      expect(find.text('Appetizers'), findsOneWidget);
      expect(find.text('Combos'), findsOneWidget);
      expect(find.text('Salads'), findsOneWidget);

      // Remaining categories (ranks 6, 7, 8) must NOT be displayed
      expect(find.text('Desserts'), findsNothing);
      expect(find.text('Sides'), findsNothing);
      expect(find.text('Snacks'), findsNothing);

      // Center text displays 5 categories
      expect(find.text('5 Categories'), findsOneWidget);
    });
  });
}

