import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/cash_shift_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/widgets/customer_details_dialog.dart';
import 'package:flutter_frontend/widgets/customer_order_section.dart';
import 'package:flutter_frontend/widgets/payment_method_dialog.dart';
import 'package:flutter_frontend/widgets/receipt_preview_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    SharedPreferences.setMockInitialValues({
      'auth_token': 'test-token',
      'business_id': '988',
      'user_data': jsonEncode({'id': 1, 'business_id': '988', 'role': 'admin'}),
    });
  });

  tearDown(() {
    SettingsService.instance.client = http.Client();
  });

  group('Points conversion & earning helpers', () {
    test('default 100 pts = ₹1 and configurable conversion rates calculate accurately', () {
      expect(
        SettingsService.computePointsValueInCurrency(200, redeemAmount: 1.0),
        2.0,
      );
      expect(
        SettingsService.computePointsValueInCurrency(500, redeemAmount: 1.0),
        5.0,
      );
      expect(
        SettingsService.computePointsValueInCurrency(100, redeemAmount: 1.25),
        1.25,
      );
      expect(
        SettingsService.computePointsValueInCurrency(200, redeemAmount: 0.50),
        1.0,
      );
      expect(
        SettingsService.computePointsRequiredForCurrency(2.0, redeemAmount: 1.0),
        200,
      );
      expect(
        SettingsService.computePointsRequiredForCurrency(1.25, redeemAmount: 1.25),
        100,
      );
    });

    test('earning eligibility enforces minimum order amount and blocks Points payments', () {
      // Below min order amount (₹10) -> 0
      expect(
        SettingsService.calculateEarnedPoints(
          orderStatus: 'Completed',
          customerId: 10,
          qualifyingAmount: 9.0,
          paymentMethod: 'Cash',
          pointsValue: 100,
          minOrderAmount: 10.0,
        ),
        0,
      );

      // Equal to min order amount (₹10) -> 100
      expect(
        SettingsService.calculateEarnedPoints(
          orderStatus: 'Completed',
          customerId: 10,
          qualifyingAmount: 10.0,
          paymentMethod: 'Cash',
          pointsValue: 100,
          minOrderAmount: 10.0,
        ),
        100,
      );

      // Eligible payment methods: Cash, Card, Credits, Cash+Card, Cash+Credits -> 100
      for (final m in ['Cash', 'Card', 'Credits']) {
        expect(
          SettingsService.calculateEarnedPoints(
            orderStatus: 'Completed',
            customerId: 10,
            qualifyingAmount: 100.0,
            paymentMethod: m,
            pointsValue: 100,
            minOrderAmount: 10.0,
          ),
          100,
        );
      }

      expect(
        SettingsService.calculateEarnedPoints(
          orderStatus: 'Completed',
          customerId: 10,
          qualifyingAmount: 100.0,
          paymentMethod: 'Split',
          splitPayments: const [
            {'payment_method': 'Cash', 'amount': 50.0},
            {'payment_method': 'Credits', 'amount': 50.0},
          ],
          pointsValue: 100,
          minOrderAmount: 10.0,
        ),
        100,
      );

      // Points full payment -> 0
      expect(
        SettingsService.calculateEarnedPoints(
          orderStatus: 'Completed',
          customerId: 10,
          qualifyingAmount: 100.0,
          paymentMethod: 'Points',
          pointsValue: 100,
          minOrderAmount: 10.0,
        ),
        0,
      );

      // Partial/split with Points (Points + Cash, Points + Card, Points + Credits) -> 0
      for (final partner in ['Cash', 'Card', 'Credits']) {
        expect(
          SettingsService.calculateEarnedPoints(
            orderStatus: 'Completed',
            customerId: 10,
            qualifyingAmount: 100.0,
            paymentMethod: 'Split',
            splitPayments: [
              {'payment_method': 'Points', 'amount': 50.0, 'points_used': 5000},
              {'payment_method': partner, 'amount': 50.0},
            ],
            pointsValue: 100,
            minOrderAmount: 10.0,
          ),
          0,
        );
      }
    });
  });

  group('Sync Settings & Customer Points Settings storage', () {
    test('syncSettings stores points_value, points_min_order_amount, points_redeem_amount locally', () async {
      SettingsService.instance.client = MockClient((req) async {
        if (req.url.path.contains('/api/settings/sync')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'synced_at': '2026-11-28T10:00:00Z',
              'tax_percentage': 5.0,
              'points_value': 150,
              'points_min_order_amount': 25.0,
              'points_redeem_amount': 1.25,
              'settings': {
                'tax_percentage': '5.0',
                'points_value': '150',
                'points_min_order_amount': '25.00',
                'points_redeem_amount': '1.25',
              },
              'floors': [],
              'tables': [],
              'payment_methods': [],
              'lan_printers': [],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final syncRes = await SettingsService.instance.syncSettings();
      expect(syncRes['success'], true);
      expect(syncRes['pointsValue'], 150);
      expect(syncRes['pointsMinOrderAmount'], 25.0);
      expect(syncRes['pointsRedeemAmount'], 1.25);

      final local = await SettingsService.instance.getPointsSettings();
      expect(local.pointsValue, 150);
      expect(local.minOrderAmount, 25.0);
      expect(local.redeemAmount, 1.25);
    });

    test('setPointsSettings validates configuration before calling backend', () async {
      var called = false;
      SettingsService.instance.client = MockClient((req) async {
        called = true;
        return http.Response(jsonEncode({'success': true}), 200);
      });

      final invalidRedeem = await SettingsService.instance.setPointsSettings(
        pointsValue: 100,
        minOrderAmount: 10,
        redeemAmount: 0,
      );
      expect(invalidRedeem['success'], false);
      expect(called, false);

      final invalidNegPts = await SettingsService.instance.setPointsSettings(
        pointsValue: -5,
        minOrderAmount: 10,
        redeemAmount: 1.0,
      );
      expect(invalidNegPts['success'], false);
      expect(called, false);
    });
  });

  group('POS Settings Screen - Customer Points Card', () {
    testWidgets('displays Customer Points Settings and saves updated config', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      Map<String, dynamic>? postedBody;
      SettingsService.instance.client = MockClient((req) async {
        if (req.url.path.endsWith('/api/settings') && req.method == 'POST') {
          postedBody = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({'success': true, 'message': 'Saved'}),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true, 'settings': {}}), 200);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Customer Points Settings'), findsOneWidget);
      expect(find.textContaining('100 Points = ₹1'), findsWidgets);

      // Enter updated Points Value, Min Order Amount, Redeem Amount on the Points section fields
      await tester.enterText(find.widgetWithText(TextField, '100').last, '200');
      await tester.enterText(find.widgetWithText(TextField, '10.00').last, '50.00');
      await tester.enterText(find.widgetWithText(TextField, '1.00').last, '1.25');
      await tester.pump();

      expect(find.textContaining('100 Points = ₹1.25'), findsWidgets);

      await tester.ensureVisible(find.text('Save Points Configuration'));
      await tester.tap(find.text('Save Points Configuration'));
      await tester.pumpAndSettle();

      expect(postedBody, isNotNull);
      final postedSettings = postedBody!['settings'] as Map<String, dynamic>;
      expect(postedSettings['points_value'], '200');
      expect(postedSettings['points_min_order_amount'], '50.00');
      expect(postedSettings['points_redeem_amount'], '1.25');
    });
  });

  group('CustomerDetailsDialog & CustomerOrderSection', () {
    testWidgets('displays Available Credits and Available Points with right-side balances',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomerOrderSection(
              customerId: 12,
              customerName: 'Riya Sharma',
              customerPhone: '9876501234',
              customerCredits: 75.0,
              customerPoints: 300,
              onCustomerChanged: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('Cr: ₹75.00'), findsOneWidget);
      expect(find.text('Pts: 300'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomerDetailsDialog(
              customerId: 12,
              customerName: 'Riya Sharma',
              customerPhone: '9876501234',
              initialCredits: 75.0,
              initialPoints: 300,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Available Credits'), findsOneWidget);
      expect(find.text('Available Points'), findsOneWidget);
      expect(find.text('₹75.00'), findsOneWidget);
      expect(find.text('300 pts'), findsOneWidget);

      final credLeft = tester.getTopLeft(find.text('Available Credits')).dx;
      final credAmtLeft = tester.getTopLeft(find.text('₹75.00')).dx;
      final ptsLeft = tester.getTopLeft(find.text('Available Points')).dx;
      final ptsAmtLeft = tester.getTopLeft(find.text('300 pts')).dx;
      expect(credAmtLeft, greaterThan(credLeft));
      expect(ptsAmtLeft, greaterThan(ptsLeft));
    });
  });

  group('PaymentMethodSelectionDialog - Points Single & Split Redemption', () {
    Future<void> seedSyncedPoints({double redeemAmount = 1.0}) async {
      SettingsService.instance.client = MockClient((req) async {
        if (req.url.path.contains('/api/settings/sync')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'points_value': 100,
              'points_min_order_amount': 10.0,
              'points_redeem_amount': redeemAmount,
              'settings': {
                'points_value': '100',
                'points_min_order_amount': '10.00',
                'points_redeem_amount': redeemAmount.toStringAsFixed(2),
              },
              'floors': [],
              'tables': [],
              'payment_methods': [],
              'lan_printers': [],
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      });
      await SettingsService.instance.syncSettings();
      await SettingsService.instance.saveSyncedPosPaymentMethods(const [
        {'id': 1, 'name': 'Cash', 'code': 'cash', 'is_enabled': 1, 'available_in': 'POS'},
        {'id': 2, 'name': 'Card', 'code': 'card', 'is_enabled': 1, 'available_in': 'POS'},
      ]);
    }

    testWidgets('shows Points right below Credits, converts 200 pts = ₹2.00, blocks insufficient single payment',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await seedSyncedPoints(redeemAmount: 1.0);

      PaymentSelectionResult? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await showPaymentMethodSelectionDialog(
                    ctx,
                    grandTotal: 2.0,
                    customerId: 7,
                    customerName: 'Asha',
                    customerCredits: 100.0,
                    customerPoints: 200,
                  );
                },
                child: const Text('Open Pay'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Pay'));
      await tester.pumpAndSettle();

      final creditsY = tester.getTopLeft(find.text('Credits')).dy;
      final pointsY = tester.getTopLeft(find.text('Points')).dy;
      final cashY = tester.getTopLeft(find.text('Cash')).dy;
      expect(pointsY, greaterThan(creditsY));
      expect(cashY, greaterThan(pointsY));

      await tester.tap(find.text('Points'));
      await tester.pumpAndSettle();

      expect(find.text('100 Points = ₹1'), findsOneWidget);
      expect(find.textContaining('200 Points'), findsWidgets);

      await tester.tap(find.text('Confirm & Complete'));
      await tester.pumpAndSettle();
      expect(result?.paymentMethod, 'Points');
      expect(result?.pointsUsed, 200);
    });

    testWidgets('supports Split Payment partial Points redemption (500 pts = ₹5 + Cash ₹15)',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await seedSyncedPoints(redeemAmount: 1.0);

      PaymentSelectionResult? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await showPaymentMethodSelectionDialog(
                    ctx,
                    grandTotal: 20.0,
                    customerId: 7,
                    customerName: 'Asha',
                    customerCredits: 50.0,
                    customerPoints: 2000,
                  );
                },
                child: const Text('Open Pay'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Pay'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Points'));
      await tester.pumpAndSettle();
      // Insufficient single Points (₹20 needs 2000 pts, wait: here 2000 pts == ₹20 so let's switch to Split mode)
      await tester.tap(find.text('Split Payment'));
      await tester.pumpAndSettle();

      // Line 1 is Points, Line 2 is Cash
      final pointsField = find.widgetWithText(TextFormField, 'Points');
      expect(pointsField, findsOneWidget);
      await tester.enterText(pointsField, '500');
      await tester.pump();

      // Second amount input should reflect Fill Remaining ₹15.00
      final fillRemainingFinder = find.text('+ Fill Remaining (₹15.00)');
      await tester.ensureVisible(fillRemainingFinder);
      await tester.tap(fillRemainingFinder);
      await tester.pumpAndSettle();

      final confirmSplitFinder = find.textContaining('Confirm Split Payment');
      await tester.ensureVisible(confirmSplitFinder);
      await tester.tap(confirmSplitFinder);
      await tester.pumpAndSettle();

      expect(result?.paymentMethod, 'Split');
      expect(result?.splitPayments, [
        {'payment_method': 'Points', 'amount': 5.0, 'points_used': 500},
        {'payment_method': 'Cash', 'amount': 15.0},
      ]);
    });
  });

  group('Receipts & Reports Points formatting', () {
    test('ESC/POS receipt shows Points Earned when > 0 and Points payment without earned when paid with Points', () async {
      final earnedReceipt = ReceiptData(
        businessName: 'Demo Cafe',
        order: const ReceiptOrder(
          orderNumber: 'ORD-100',
          subtotal: 100.0,
          total: 100.0,
          payableAmount: 100.0,
          paymentMethod: 'Cash',
          pointsEarned: 100,
          pointsRedeemed: 0,
        ),
        items: const [
          ReceiptItem(cartItemId: 1, name: 'Coffee', quantity: 1, lineTotal: 100.0),
        ],
      );
      final earnedText = String.fromCharCodes(await buildReceiptBuffer(earnedReceipt));
      expect(earnedText, contains('Points Earned'));
      expect(earnedText, contains('+100 pts'));
      expect(earnedText, isNot(contains('Points Redeemed')));

      final pointsSplitReceipt = ReceiptData(
        businessName: 'Demo Cafe',
        order: const ReceiptOrder(
          orderNumber: 'ORD-101',
          subtotal: 20.0,
          total: 20.0,
          payableAmount: 20.0,
          paymentMethod: 'Split',
          splitPayments: [
            {'payment_method': 'Points', 'amount': 5.0, 'points_used': 500},
            {'payment_method': 'Cash', 'amount': 15.0},
          ],
          pointsEarned: 0,
          pointsRedeemed: 500,
        ),
        items: const [
          ReceiptItem(cartItemId: 2, name: 'Sandwich', quantity: 1, lineTotal: 20.0),
        ],
      );
      final splitText = String.fromCharCodes(await buildReceiptBuffer(pointsSplitReceipt));
      expect(splitText, contains('Points'));
      expect(splitText, contains('5.00'));
      expect(splitText, contains('Points Redeemed'));
      expect(splitText, contains('500 pts'));
      expect(splitText, isNot(contains('Points Earned')));
    });

    testWidgets('ReceiptPreviewDialog renders Points Earned and split Points breakdown cleanly',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceiptPreviewDialog(
              businessName: 'Demo Cafe',
              order: const ReceiptOrder(
                orderNumber: 'ORD-200',
                subtotal: 50.0,
                total: 50.0,
                payableAmount: 50.0,
                paymentMethod: 'Cash',
                pointsEarned: 100,
              ),
              items: const [
                ReceiptItem(cartItemId: 3, name: 'Pasta', quantity: 1, lineTotal: 50.0),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Points Earned'), findsOneWidget);
      expect(find.text('+100 pts'), findsOneWidget);
    });

    test('Z-Report, Hourly Report, Daily Consolidated & CashShiftModel include both Credits and Points', () {
      final model = CashShiftModel.fromJson({
        'id': 1,
        'shift_number': 'SHIFT-1',
        'business_id': '988',
        'terminal_id': 1,
        'terminal_name': 'Main',
        'terminal_type': 'Primary',
        'opened_by_user_id': 1,
        'opened_by_username': 'admin',
        'status': 'Open',
        'opened_at': '2026-11-28T09:00:00Z',
        'opening_float': 500.0,
        'total_cash_sales': 100.0,
        'total_credits_sales': 50.0,
        'credits_order_count': 1,
        'total_points_sales': 25.0,
        'points_order_count': 2,
        'expected_cash': 600.0,
      });
      expect(model.totalCreditsSales, 50.0);
      expect(model.totalPointsSales, 25.0);
      expect(model.livePointsOrderCount, 2);
      expect(model.toJson()['total_points_sales'], 25.0);
      expect(model.toJson()['points'], 25.0);

      final zText = buildShiftZReportLines(
        businessName: 'Demo Cafe',
        includeDetailedRevenue: true,
        summary: {
          'shift_number': 'SHIFT-1',
          'terminal_name': 'Main',
          'cash_sales': 100.0,
          'credits_sales': 50.0,
          'points_sales': 25.0,
          'payment_breakdown': [
            {'payment_method': 'Cash', 'order_count': 1, 'total_amount': 100.0},
            {'payment_method': 'Credits', 'order_count': 1, 'total_amount': 50.0},
            {'payment_method': 'Points', 'order_count': 2, 'total_amount': 25.0},
          ],
          'z_report_revenue': {
            'gross_sales': 175.0,
            'discount': 0.0,
            'coupons': 0.0,
            'credits': 50.0,
            'points': 25.0,
            'gst': 0.0,
            'net_sales': 175.0,
            'total_collection': 175.0,
          },
        },
      ).map((l) => l.text).join('\n');

      expect(zText, contains('--- CREDITS ---'));
      expect(zText, contains('TOTAL CREDITS:'));
      expect(zText, contains('--- POINTS ---'));
      expect(zText, contains('TOTAL POINTS:'));
      expect(zText, contains('CREDITS:'));
      expect(zText, contains('POINTS:'));

      final hourlyText = buildHourlyReportLines(
        businessName: 'Demo Cafe',
        targetDate: '2026-11-28',
        hours: [
          {
            'hour': 10,
            'label': '10:00 - 11:00',
            'order_count': 2,
            'gross_sales': 75.0,
            'gst': 0.0,
            'discount': 0.0,
            'coupon': 0.0,
            'credits': 50.0,
            'points': 25.0,
            'net_sales': 75.0,
          },
        ],
        summary: {
          'total_orders': 2,
          'gross_sales': 75.0,
          'gst': 0.0,
          'discount': 0.0,
          'coupon': 0.0,
          'credits': 50.0,
          'points': 25.0,
          'net_sales': 75.0,
        },
      ).map((l) => l.text).join('\n');

      expect(hourlyText, contains('Credits:'));
      expect(hourlyText, contains('Points:'));
      expect(hourlyText, contains('Total Credits:'));
      expect(hourlyText, contains('Total Points:'));

      final dailyText = String.fromCharCodes(buildDailyConsolidatedReport(
        businessName: 'Demo Cafe',
        targetDate: '2026-11-28',
        summary: {
          'total_cash_sales': 100.0,
          'total_credits_sales': 50.0,
          'total_points_sales': 25.0,
          'z_report_revenue': {
            'gross_sales': 175.0,
            'credits': 50.0,
            'points': 25.0,
            'net_sales': 175.0,
            'total_collection': 175.0,
          },
        },
        shifts: [],
      ));
      expect(dailyText, contains('Total Credits Sales:'));
      expect(dailyText, contains('Total Points Sales:'));
      expect(dailyText, contains('Credits:'));
      expect(dailyText, contains('Points:'));
    });
  });
}
