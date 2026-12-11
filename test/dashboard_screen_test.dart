import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/screens/dashboard_screen.dart';
import 'package:flutter_frontend/services/dashboard_service.dart';
import 'package:flutter_frontend/widgets/api_error_toaster.dart';

/// Canned /api/dashboard/* payloads, shaped exactly like the real backend's.
http.Client _stubClient({bool fail = false}) {
  return MockClient((request) async {
    if (fail) return http.Response('{"success":false,"message":"boom"}', 500);

    final path = request.url.path;

    if (path.endsWith('/summary')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'date': '2026-08-01',
          'summary': {
            'total_orders': 142,
            'completed_orders': 138,
            'total_sales': 4250.00,
            'total_revenue': 3840.00,
            'total_discount': 120.00,
            'total_tax': 384.00,
            'net_sales': 3411.00,
            'avg_order_value': 27.04,
            'discount_rate': 2.8,
            'tax_rate': 9.0,
            'top_product': {
              'product_name': 'Spicy Ramen',
              'image_url': null,
              'quantity': 48,
              'revenue': 720.00,
            },
          },
          'previous': {'total_orders': 126, 'avg_order_value': 24.15},
          'growth': {'sales': 12.5, 'revenue': 8.2, 'orders': 12.7, 'net_sales': 6.4},
        }),
        200,
      );
    }

    if (path.endsWith('/sales-trend')) {
      const labels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      const revenues = [420.5, 610.0, 380.25, 890.0, 720.75, 1010.0, 1240.5];
      return http.Response(
        jsonEncode({
          'success': true,
          'mode': 'daily',
          'series': [
            for (int i = 0; i < labels.length; i++)
              {
                'label': labels[i],
                'sub_label': 'Jul ${26 + i}',
                'start_date': '2026-07-${26 + i}',
                'end_date': '2026-07-${26 + i}',
                'orders': 10 + i,
                'revenue': revenues[i],
                'sales': revenues[i],
              },
          ],
        }),
        200,
      );
    }

    if (path.endsWith('/top-products')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'products': [
            for (int i = 0; i < 5; i++)
              {
                'rank': i + 1,
                'product_name': 'Product ${i + 1}',
                'image_url': null,
                'quantity': 48 - (i * 6),
                'revenue': 720.0 - (i * 90),
                'growth': i.isEven ? 15.0 : -2.0,
              },
          ],
        }),
        200,
      );
    }

    if (path.endsWith('/category-sales')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'date': '2026-08-01',
          'total_sales': 4250.00,
          'categories': [
            {
              'category_id': 1,
              'category_name': 'Main Course',
              'sales_amount': 2125.00,
              'units_sold': 58,
              'orders_count': 45,
              'percentage': 50.0,
              'color': '#10B981',
            },
            {
              'category_id': 2,
              'category_name': 'Beverages',
              'sales_amount': 1275.00,
              'units_sold': 42,
              'orders_count': 38,
              'percentage': 30.0,
              'color': '#3B82F6',
            },
            {
              'category_id': 3,
              'category_name': 'Desserts',
              'sales_amount': 850.00,
              'units_sold': 24,
              'orders_count': 20,
              'percentage': 20.0,
              'color': '#F59E0B',
            },
          ],
        }),
        200,
      );
    }

    if (path.endsWith('/recent-orders')) {
      final page = int.tryParse(request.url.queryParameters['page'] ?? '1') ?? 1;
      return http.Response(
        jsonEncode({
          'success': true,
          'orders': [
            for (int i = 0; i < 10; i++)
              {
                'id': ((page - 1) * 10) + i + 1,
                'order_number': 'ORD-${4921 + ((page - 1) * 10) + i}',
                'customer_name': 'Customer ${((page - 1) * 10) + i + 1}',
                'table_name': null,
                'order_type': 'QuickSale',
                'grand_total': 42.50 + i,
                'payment_method': i.isEven ? 'Credit Card' : 'Cash',
                'payment_status': 'Paid',
                'order_status': 'Completed',
                'created_at': '2026-08-01T14:22:00.000Z',
              },
          ],
          'pagination': {'total': 142, 'page': page, 'limit': 10, 'totalPages': 15},
        }),
        200,
      );
    }

    return http.Response('{"success":false,"message":"unknown route"}', 404);
  });
}

Future<void> _pumpDashboard(WidgetTester tester, Size size) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DashboardScreen())));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiErrorToaster.resetForTest();
    DashboardService.instance.client = _stubClient();
  });

  tearDown(() => ApiErrorToaster.resetForTest());

  group('DashboardScreen layout', () {
    // Overflows and paint failures surface as exceptions, which takeException()
    // reports — so each size is a real regression check on the responsive rules.
    for (final entry in {
      'desktop': const Size(1600, 1000),
      'laptop': const Size(1280, 900),
      'tablet': const Size(900, 1200),
      'phone': const Size(420, 900),
    }.entries) {
      testWidgets('renders without overflow on ${entry.key}', (tester) async {
        await _pumpDashboard(tester, entry.value);

        expect(tester.takeException(), isNull);
        expect(find.text('Dashboard'), findsOneWidget);
        expect(find.text('Recent Orders'), findsOneWidget);
        expect(find.text('Category Sales'), findsOneWidget);
      });
    }
  });

  testWidgets('summary cards and category sales donut chart show the values returned by the API', (tester) async {
    await _pumpDashboard(tester, const Size(1600, 1000));

    expect(find.text('₹4,250.00'), findsOneWidget); // Today's Sales
    expect(find.text('142'), findsOneWidget); // Total Orders
    expect(find.text('₹3,840.00'), findsOneWidget); // Today's Revenue
    expect(find.text('₹27.04'), findsOneWidget); // Avg. Order Value
    expect(find.text('₹120.00'), findsOneWidget); // Discounts Given
    expect(find.text('₹384.00'), findsOneWidget); // Tax Collected
    expect(find.text('₹3,411.00'), findsOneWidget); // Net Sales
    // Top Product's value, and again as the Top Sold Qty card's sub-label.
    expect(find.text('Spicy Ramen'), findsNWidgets(2));
    expect(find.text('48 units'), findsOneWidget); // Top Sold Qty

    // Category Sales Donut Card
    expect(find.text('Category Sales'), findsOneWidget);
    expect(find.text('Main Course'), findsOneWidget);
    expect(find.text('50.0%'), findsOneWidget);
    expect(find.text('Beverages'), findsOneWidget);
    expect(find.text('30.0%'), findsOneWidget);
    expect(find.text('Desserts'), findsOneWidget);
    expect(find.text('20.0%'), findsOneWidget);
  });

  testWidgets('recent orders pagination requests the next page server-side',
      (tester) async {
    await _pumpDashboard(tester, const Size(1600, 1000));

    expect(find.text('Showing 1–10 of 142 orders'), findsOneWidget);
    expect(find.text('#ORD-4921'), findsOneWidget);

    final nextPage = find.byIcon(Icons.chevron_right_rounded);
    await tester.ensureVisible(nextPage);
    await tester.pumpAndSettle();
    await tester.tap(nextPage);
    await tester.pumpAndSettle();

    expect(find.text('Showing 11–20 of 142 orders'), findsOneWidget);
    expect(find.text('#ORD-4931'), findsOneWidget);
    expect(find.text('#ORD-4921'), findsNothing);
  });

  testWidgets('a failing API renders the error state with a retry', (tester) async {
    DashboardService.instance.client = _stubClient(fail: true);
    await _pumpDashboard(tester, const Size(1280, 900));

    expect(tester.takeException(), isNull);
    expect(find.text('Could not load this section'), findsWidgets);
    expect(find.text('Try Again'), findsWidgets);
  });
}

