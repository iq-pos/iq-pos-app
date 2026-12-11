import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/screens/sales_history_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/order_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  final sampleOrderSingleProduct = {
    'id': 0,
    'order_number': 'ORD-9999',
    'order_status': 'Completed',
    'order_type': 'QuickSale',
    'payment_method': 'Cash',
    'subtotal': 100.0,
    'discount_amount': 0.0,
    'tax_amount': 5.0,
    'tax_percentage': 5.0,
    'grand_total': 105.0,
    'created_at': '2026-11-22 14:00:00',
    'items': [
      {
        'id': 101,
        'order_id': 1,
        'product_name': 'Bubble Tea',
        'quantity': 1,
        'price': 100.0,
        'line_total': 100.0,
      }
    ],
  };

  setUp(() {
    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: '988',
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleAnalyticsDashboard: true,
        modulePrinters: true,
        moduleBarcode: true,
        moduleEmailConfiguration: true,
        moduleStockManagement: true,
        moduleSmartOrdering: true,
      ),
    );

    SharedPreferences.setMockInitialValues({});

    final client = MockClient((request) async {
      final url = request.url.toString();

      if (url.contains('/api/orders/1') || url.contains('/api/orders')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'orders': [sampleOrderSingleProduct],
            'order': sampleOrderSingleProduct,
            'total': 1,
          }),
          200,
        );
      }

      return http.Response(
        jsonEncode({
          'success': true,
          'orders': [sampleOrderSingleProduct],
          'order': sampleOrderSingleProduct,
        }),
        200,
      );
    });

    OrderService.instance.client = client;
  });

  tearDown(() {
    BusinessModuleService.instance.resetToDefault();
  });

  Future<void> settle(WidgetTester tester, {int ticks = 15}) async {
    await tester.pump();
    for (var i = 0; i < ticks; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    tester.takeException();
  }

  Widget createSalesHistoryWidget({Size size = const Size(1280, 900)}) {
    return MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(size: size),
          child: const SalesHistoryScreen(),
        ),
      ),
    );
  }

  group('Sales History - Order Details Popup UI Alignment Fix', () {
    testWidgets('Order Details popup positions summary section directly above bottom action buttons for 1 product', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createSalesHistoryWidget());
      await settle(tester);

      // Verify the order row is displayed in the sales table
      expect(find.text('#ORD-9999'), findsOneWidget);

      // Tap the order row to open Order Details dialog
      await tester.tap(find.text('#ORD-9999'));
      await settle(tester);

      // Verify Order Details dialog is open
      expect(find.text('Order Details — #ORD-9999'), findsOneWidget);
      expect(find.text('Bubble Tea'), findsOneWidget);
      expect(find.text('Grand Total:'), findsOneWidget);
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('₹105.00')), findsOneWidget);

      // Check bottom action buttons
      final printReceiptButtonFinder = find.widgetWithText(ElevatedButton, 'Print Receipt');
      final closeButtonFinder = find.widgetWithText(TextButton, 'Close');
      expect(printReceiptButtonFinder, findsOneWidget);
      expect(closeButtonFinder, findsOneWidget);

      // Verify vertical positioning:
      // The Grand Total should be positioned directly above the bottom action buttons
      final grandTotalFinder = find.text('Grand Total:');
      final grandTotalRect = tester.getRect(grandTotalFinder);
      final printButtonRect = tester.getRect(printReceiptButtonFinder);

      // The gap between Grand Total bottom and the Print Receipt button top should be small (< 45px)
      final verticalDistance = printButtonRect.top - grandTotalRect.bottom;
      expect(verticalDistance, lessThan(45.0), reason: 'Summary section should be directly above the action buttons');
      expect(verticalDistance, greaterThanOrEqualTo(0.0));

      // Close the dialog
      await tester.tap(closeButtonFinder);
      await settle(tester);
      expect(find.text('Order Details — #ORD-9999'), findsNothing);
    });

    testWidgets('Order Details popup displays multiple products with scrollable top and pinned bottom summary', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final sampleOrderMultiProducts = {
        'id': 0,
        'order_number': 'ORD-8888',
        'order_status': 'Completed',
        'order_type': 'QuickSale',
        'payment_method': 'Card',
        'subtotal': 500.0,
        'discount_amount': 0.0,
        'tax_amount': 25.0,
        'tax_percentage': 5.0,
        'grand_total': 525.0,
        'created_at': '2026-11-22 14:30:00',
        'items': List.generate(
          6,
          (i) => {
            'id': 200 + i,
            'order_id': 0,
            'product_name': 'Item #${i + 1}',
            'quantity': 2,
            'price': 40.0,
            'line_total': 80.0,
          },
        ),
      };

      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'orders': [sampleOrderMultiProducts],
            'order': sampleOrderMultiProducts,
            'total': 1,
          }),
          200,
        );
      });
      OrderService.instance.client = client;

      await tester.pumpWidget(createSalesHistoryWidget());
      await settle(tester);

      expect(find.text('#ORD-8888'), findsOneWidget);
      await tester.tap(find.text('#ORD-8888'));
      await settle(tester);

      expect(find.text('Order Details — #ORD-8888'), findsOneWidget);
      expect(find.text('Items (6):'), findsOneWidget);
      expect(find.text('Item #1'), findsOneWidget);
      expect(find.text('Grand Total:'), findsOneWidget);
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('₹525.00')), findsOneWidget);

      final printBtn = find.widgetWithText(ElevatedButton, 'Print Receipt');
      final grandTotalRect = tester.getRect(find.text('Grand Total:'));
      final printBtnRect = tester.getRect(printBtn);
      final verticalDistance = printBtnRect.top - grandTotalRect.bottom;
      expect(verticalDistance, lessThan(45.0));

      await tester.tap(find.widgetWithText(TextButton, 'Close'));
      await settle(tester);
      expect(find.text('Order Details — #ORD-8888'), findsNothing);
    });
  });
}
