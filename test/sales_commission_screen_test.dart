import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/screens/sales_commission_screen.dart';
import 'package:flutter_frontend/screens/staff_commission_details_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/sales_commission_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/utils/sales_commission_helpers.dart';
import 'package:flutter_frontend/widgets/app_header.dart';
import 'package:flutter_frontend/widgets/date_range_picker_popup.dart';
import 'package:flutter_frontend/widgets/sales_commission_chart.dart';
import 'package:flutter_frontend/widgets/sidebar_widget.dart';
import 'package:flutter_frontend/widgets/staff_commission_pie_chart.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final userJson = jsonEncode({
    'id': 1,
    'business_id': '988',
    'username': 'admin_988',
    'email': 'admin@example.com',
    'role': 'Admin',
    'status': 'Active',
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: userJson,
    });
    await TerminalService.instance.clearTerminal();
  });

  tearDown(() {
    SalesCommissionService.instance.client = http.Client();
  });

  group('Sales Commission Helpers', () {
    test('CommissionDateFilter exposes only Today, Yesterday, Last 7 Days, Custom Date', () {
      expect(
        CommissionDateFilter.values.map((f) => f.label).toList(),
        ['Today', 'Yesterday', 'Last 7 Days', 'Custom Date'],
      );
    });

    test('dateRangeForCommissionFilter computes exact bounds for all 4 options', () {
      final anchor = DateTime(2026, 12, 6, 15, 30);

      final todayRange = dateRangeForCommissionFilter(
        CommissionDateFilter.today,
        now: anchor,
      );
      expect(todayRange.startDate, DateTime(2026, 12, 6, 0, 0, 0));
      expect(todayRange.endDate, DateTime(2026, 12, 6, 23, 59, 59));

      final yesterdayRange = dateRangeForCommissionFilter(
        CommissionDateFilter.yesterday,
        now: anchor,
      );
      expect(yesterdayRange.startDate, DateTime(2026, 12, 5, 0, 0, 0));
      expect(yesterdayRange.endDate, DateTime(2026, 12, 5, 23, 59, 59));

      final last7 = dateRangeForCommissionFilter(
        CommissionDateFilter.last7Days,
        now: anchor,
      );
      expect(last7.startDate, DateTime(2026, 11, 30, 0, 0, 0));
      expect(last7.endDate, DateTime(2026, 12, 6, 23, 59, 59));

      final custom = dateRangeForCommissionFilter(
        CommissionDateFilter.customDate,
        now: anchor,
        customRange: DateTimeRange(
          start: DateTime(2026, 12, 1),
          end: DateTime(2026, 12, 4),
        ),
      );
      expect(custom.startDate, DateTime(2026, 12, 1, 0, 0, 0));
      expect(custom.endDate, DateTime(2026, 12, 4, 23, 59, 59));
    });

    test('buildStaffCommissionPieSlices computes sorted contributions & percentages', () {
      final slices = buildStaffCommissionPieSlices([
        const StaffCommissionSummary(
          userId: 1,
          username: 'anu',
          role: 'Cashier',
          status: 'Active',
          orderCount: 1,
          productBasedCommissionEarned: 0,
          fixedAmountCommissionEarned: 0,
          percentageBasedCommissionEarned: 50,
          totalCommissionAmount: 50,
        ),
        const StaffCommissionSummary(
          userId: 2,
          username: 'ravi',
          role: 'Staff',
          status: 'Active',
          orderCount: 3,
          productBasedCommissionEarned: 150,
          fixedAmountCommissionEarned: 0,
          percentageBasedCommissionEarned: 0,
          totalCommissionAmount: 150,
        ),
        const StaffCommissionSummary(
          userId: 3,
          username: 'zero_user',
          role: 'Staff',
          status: 'Active',
          orderCount: 0,
          productBasedCommissionEarned: 0,
          fixedAmountCommissionEarned: 0,
          percentageBasedCommissionEarned: 0,
          totalCommissionAmount: 0,
        ),
      ]);

      expect(slices, hasLength(2));
      expect(slices[0].staffName, 'ravi');
      expect(slices[0].percentage, closeTo(75.0, 0.01));
      expect(slices[1].staffName, 'anu');
      expect(slices[1].percentage, closeTo(25.0, 0.01));
    });

    test(
      'groupCommissionEntriesByOrder aggregates multiple rules for the same order',
      () {
        final entries = [
          CommissionLedgerEntry(
            id: 1,
            orderId: 101,
            orderNumber: '10045',
            orderType: 'DineIn',
            orderGrandTotal: 450.0,
            productName: 'Paneer Tikka',
            categoryName: 'Starters',
            groupName: 'VIP',
            ruleSource: 'product_group',
            commissionType: 'Percentage',
            configuredValue: 1.0,
            eligibleAmount: 250.0,
            commissionAmount: 2.5,
            createdAt: '2026-12-06T10:15:00Z',
          ),
          CommissionLedgerEntry(
            id: 2,
            orderId: 101,
            orderNumber: '10045',
            orderType: 'DineIn',
            orderGrandTotal: 450.0,
            productName: 'Biryani',
            categoryName: 'Mains',
            groupName: 'VIP',
            ruleSource: 'product_group',
            commissionType: 'Fixed',
            configuredValue: 5.0,
            eligibleAmount: 200.0,
            commissionAmount: 5.0,
            createdAt: '2026-12-06T10:15:00Z',
          ),
          CommissionLedgerEntry(
            id: 3,
            orderId: 102,
            orderNumber: '#10048',
            orderType: 'QuickSale',
            orderGrandTotal: 300.0,
            productName: null,
            categoryName: null,
            groupName: null,
            ruleSource: 'staff_percentage',
            commissionType: 'Percentage',
            configuredValue: 2.0,
            eligibleAmount: 300.0,
            commissionAmount: 8.0,
            createdAt: '2026-12-06T11:20:00Z',
          ),
        ];

        final grouped = groupCommissionEntriesByOrder(entries);
        expect(grouped, hasLength(2));

        expect(grouped[0].displayOrderNumber, '#10045');
        expect(grouped[0].orderTypeLabel, 'Dine-In');
        expect(grouped[0].productValue, 450.0);
        expect(grouped[0].commissionAmount, 7.5);
        expect(grouped[0].entries, hasLength(2));

        expect(grouped[1].displayOrderNumber, '#10048');
        expect(grouped[1].orderTypeLabel, 'Quick Sale');
        expect(grouped[1].productValue, 300.0);
        expect(grouped[1].commissionAmount, 8.0);
      },
    );

    test(
      'computeOrderTypeBreakdown & buildLast7DaysCommissionPoints aggregate accurately',
      () {
        final anchorDay = DateTime(2026, 12, 6);
        final entries = [
          CommissionLedgerEntry(
            id: 1,
            orderId: 201,
            orderNumber: '201',
            orderType: 'DineIn',
            orderGrandTotal: 1000.0,
            productName: 'Item A',
            categoryName: null,
            groupName: null,
            ruleSource: 'product_group',
            commissionType: 'Percentage',
            configuredValue: 1.0,
            eligibleAmount: 500.0,
            commissionAmount: 5.0,
            createdAt: '2026-12-06T09:00:00',
          ),
          CommissionLedgerEntry(
            id: 2,
            orderId: 201,
            orderNumber: '201',
            orderType: 'DineIn',
            orderGrandTotal: 1000.0,
            productName: 'Item B',
            categoryName: null,
            groupName: null,
            ruleSource: 'product_group',
            commissionType: 'Fixed',
            configuredValue: 2.5,
            eligibleAmount: 500.0,
            commissionAmount: 2.5,
            createdAt: '2026-12-06T09:00:00',
          ),
          CommissionLedgerEntry(
            id: 3,
            orderId: 202,
            orderNumber: '202',
            orderType: 'QuickSale',
            orderGrandTotal: 500.0,
            productName: null,
            categoryName: null,
            groupName: null,
            ruleSource: 'staff_percentage',
            commissionType: 'Percentage',
            configuredValue: 1.6,
            eligibleAmount: 500.0,
            commissionAmount: 8.0,
            createdAt: '2026-11-30T14:00:00',
          ),
          CommissionLedgerEntry(
            id: 4,
            orderId: 203,
            orderNumber: '203',
            orderType: 'Takeaway',
            orderGrandTotal: 250.0,
            productName: null,
            categoryName: null,
            groupName: null,
            ruleSource: 'staff_fixed',
            commissionType: 'Fixed',
            configuredValue: 4.0,
            eligibleAmount: 250.0,
            commissionAmount: 4.0,
            createdAt: '2026-12-06T12:00:00',
          ),
        ];

        final breakdown = computeOrderTypeBreakdown(entries);
        expect(breakdown.dineInAmount, 7.5);
        expect(breakdown.quickSaleAmount, 8.0);
        expect(breakdown.otherTypes, hasLength(1));
        expect(breakdown.otherTypes.first.label, 'Takeaway');
        expect(breakdown.otherTypes.first.amount, 4.0);
        expect(breakdown.totalAmount, 19.5);

        final points = buildLast7DaysCommissionPoints(
          entries,
          endDate: anchorDay,
        );
        expect(points, hasLength(7));
        expect(points.first.label, '30 Nov');
        expect(points.first.amount, 8.0);
        expect(points.first.percentage, closeTo(1.6, 0.001));

        expect(points.last.label, '06 Dec');
        expect(points.last.amount, closeTo(11.5, 0.001));
        expect(points.last.percentage, closeTo(0.92, 0.001));
      },
    );

    test(
      'resolveCommissionDisplayName & resolveCommissionItemSource hide raw rule sources',
      () {
        final businessEntry = CommissionLedgerEntry(
          id: 1,
          orderId: 10,
          orderNumber: '10',
          orderType: 'DineIn',
          orderGrandTotal: 585.0,
          productName: null,
          categoryName: null,
          groupName: null,
          ruleSource: 'business_config',
          commissionType: 'Fixed',
          configuredValue: 20.0,
          eligibleAmount: 585.0,
          commissionAmount: 20.0,
        );
        final userEntry = CommissionLedgerEntry(
          id: 2,
          orderId: 10,
          orderNumber: '10',
          orderType: 'DineIn',
          orderGrandTotal: 585.0,
          productName: 'Burger',
          categoryName: null,
          groupName: null,
          ruleSource: 'staff_user',
          commissionType: 'Percentage',
          configuredValue: 10.0,
          eligibleAmount: 200.0,
          commissionAmount: 20.0,
        );
        final categoryGroupEntry = CommissionLedgerEntry(
          id: 3,
          orderId: 10,
          orderNumber: '10',
          orderType: 'DineIn',
          orderGrandTotal: 585.0,
          productName: 'Chicken Pizza',
          categoryName: 'Pizza',
          groupName: 'Category',
          ruleSource: 'category_group',
          commissionType: 'Percentage',
          configuredValue: 10.0,
          eligibleAmount: 200.0,
          commissionAmount: 20.0,
        );
        final productGroupEntry = CommissionLedgerEntry(
          id: 4,
          orderId: 10,
          orderNumber: '10',
          orderType: 'DineIn',
          orderGrandTotal: 585.0,
          productName: 'Lemon Juice',
          categoryName: 'Drinks',
          groupName: 'Product',
          ruleSource: 'product_group',
          commissionType: 'Percentage',
          configuredValue: 10.0,
          eligibleAmount: 30.0,
          commissionAmount: 3.0,
        );

        expect(resolveCommissionItemSource(businessEntry), 'Order Rule');
        expect(
          resolveCommissionDisplayName(businessEntry),
          'Business Commission',
        );

        expect(resolveCommissionItemSource(userEntry), 'Burger');
        expect(resolveCommissionDisplayName(userEntry), 'Staff Commission');

        expect(resolveCommissionItemSource(categoryGroupEntry), 'Chicken Pizza');
        expect(resolveCommissionDisplayName(categoryGroupEntry), 'Category');

        expect(resolveCommissionItemSource(productGroupEntry), 'Lemon Juice');
        expect(resolveCommissionDisplayName(productGroupEntry), 'Product');
      },
    );
  });

  group('Sales Commission Header & Screens', () {
    testWidgets(
      'Settings dropdown includes Sales Commission and navigates when selected',
      (tester) async {
        BusinessModuleService.instance.setMockConfig(
          BusinessModuleConfig(
            businessId: '988',
            moduleSalesCommission: true,
            updatedAt: DateTime.now(),
          ),
        );
        addTearDown(BusinessModuleService.instance.resetToDefault);

        PosSection? selected;
        tester.view.physicalSize = const Size(1400, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AppHeader(
                activeSection: PosSection.quickSale,
                onSectionSelected: (sec) => selected = sec,
              ),
            ),
          ),
        );
        await tester.pump();

        await tester.tap(find.text('Settings'));
        await tester.pumpAndSettle();

        expect(find.text('Sales Commission'), findsOneWidget);
        await tester.tap(find.text('Sales Commission'));
        await tester.pumpAndSettle();

        expect(selected, PosSection.salesCommission);
      },
    );

    testWidgets(
      'Dashboard & Specific Staff screens stay inside sidebar right-pane, show pie chart + 3 cards, date filters, and View popup isolated per staff',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        var summaryCalls = 0;
        final requestedDetailsUserIds = <int>[];

        SalesCommissionService.instance.client = MockClient((req) async {
          expect(req.url.queryParameters['business_id'], '988');
          if (req.url.path.endsWith('/api/sales-commission/staff-summary')) {
            summaryCalls++;
            return http.Response(
              jsonEncode({
                'success': true,
                'business_id': '988',
                'total_commission_amount': 185.0,
                'staff': [
                  {
                    'user_id': 7,
                    'username': 'waiter_ravi',
                    'role': 'Staff',
                    'status': 'Active',
                    'sales_commission_percentage': 5.0,
                    'order_count': 2,
                    'product_based_commission_earned': 60.0,
                    'fixed_amount_commission_earned': 50.0,
                    'percentage_based_commission_earned': 40.0,
                    'total_commission_amount': 150.0,
                  },
                  {
                    'user_id': 8,
                    'username': 'cashier_anu',
                    'role': 'Cashier',
                    'status': 'Active',
                    'sales_commission_percentage': 2.5,
                    'order_count': 1,
                    'product_based_commission_earned': 10.0,
                    'fixed_amount_commission_earned': 0.0,
                    'percentage_based_commission_earned': 25.0,
                    'total_commission_amount': 35.0,
                  },
                ],
              }),
              200,
            );
          }

          if (req.url.path.endsWith('/api/sales-commission/staff/7/details')) {
            requestedDetailsUserIds.add(7);
            final todayStr = DateTime.now().toIso8601String();
            return http.Response(
              jsonEncode({
                'success': true,
                'staff': {
                  'user_id': 7,
                  'username': 'waiter_ravi',
                  'role': 'Staff',
                  'status': 'Active',
                  'sales_commission_percentage': 5.0,
                },
                'summary': {
                  'order_count': 2,
                  'product_based_commission_earned': 60.0,
                  'fixed_amount_commission_earned': 50.0,
                  'percentage_based_commission_earned': 40.0,
                  'total_commission_earned': 150.0,
                },
                'entries': [
                  {
                    'id': 1,
                    'order_id': 91,
                    'order_number': 'ORD-0091',
                    'order_type': 'DineIn',
                    'order_grand_total': 1200.0,
                    'product_name': 'Special Platter',
                    'group_name': 'VIP Combos',
                    'rule_source': 'product_group',
                    'commission_type': 'Fixed',
                    'configured_value': 60.0,
                    'eligible_amount': 500.0,
                    'commission_amount': 60.0,
                    'created_at': todayStr,
                  },
                  {
                    'id': 2,
                    'order_id': 91,
                    'order_number': 'ORD-0091',
                    'order_type': 'DineIn',
                    'order_grand_total': 1200.0,
                    'product_name': 'Chef Salad',
                    'group_name': 'VIP Combos',
                    'rule_source': 'staff_fixed',
                    'commission_type': 'Fixed',
                    'configured_value': 50.0,
                    'eligible_amount': 300.0,
                    'commission_amount': 50.0,
                    'created_at': todayStr,
                  },
                  {
                    'id': 3,
                    'order_id': 92,
                    'order_number': '10048',
                    'order_type': 'QuickSale',
                    'order_grand_total': 800.0,
                    'product_name': null,
                    'group_name': null,
                    'rule_source': 'staff_percentage',
                    'commission_type': 'Percentage',
                    'configured_value': 5.0,
                    'eligible_amount': 800.0,
                    'commission_amount': 40.0,
                    'created_at': todayStr,
                  },
                ],
              }),
              200,
            );
          }

          if (req.url.path.endsWith('/api/sales-commission/staff/8/details')) {
            requestedDetailsUserIds.add(8);
            final todayStr = DateTime.now().toIso8601String();
            return http.Response(
              jsonEncode({
                'success': true,
                'staff': {
                  'user_id': 8,
                  'username': 'cashier_anu',
                  'role': 'Cashier',
                  'status': 'Active',
                  'sales_commission_percentage': 2.5,
                },
                'summary': {
                  'order_count': 1,
                  'product_based_commission_earned': 10.0,
                  'fixed_amount_commission_earned': 0.0,
                  'percentage_based_commission_earned': 25.0,
                  'total_commission_earned': 35.0,
                },
                'entries': [
                  {
                    'id': 9,
                    'order_id': 305,
                    'order_number': '3005',
                    'order_type': 'QuickSale',
                    'order_grand_total': 1400.0,
                    'product_name': 'Dessert Box',
                    'group_name': 'Sweets',
                    'rule_source': 'staff_user',
                    'commission_type': 'Percentage',
                    'configured_value': 2.5,
                    'eligible_amount': 1400.0,
                    'commission_amount': 35.0,
                    'created_at': todayStr,
                  },
                  {
                    'id': 10,
                    'order_id': 305,
                    'order_number': '3005',
                    'order_type': 'QuickSale',
                    'order_grand_total': 1400.0,
                    'product_name': null,
                    'group_name': null,
                    'rule_source': 'business_config',
                    'commission_type': 'Fixed',
                    'configured_value': 20.0,
                    'eligible_amount': 585.0,
                    'commission_amount': 20.0,
                    'created_at': todayStr,
                  },
                ],
              }),
              200,
            );
          }

          return http.Response(jsonEncode({'success': false}), 404);
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  AppHeader(
                    activeSection: PosSection.salesCommission,
                    onSectionSelected: (_) {},
                  ),
                  Expanded(
                    child: Row(
                      children: [
                        SidebarWidget(
                          selectedSection: PosSection.salesCommission,
                          isListView: true,
                          primarySections: kSidebarPrimarySections,
                          bottomSections: kSidebarBottomSections,
                          onSectionSelected: (_) {},
                          onToggleToList: () {},
                          onToggleToGrid: () {},
                        ),
                        const Expanded(child: SalesCommissionScreen()),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(summaryCalls, 1);
        expect(find.byType(SidebarWidget), findsOneWidget);
        expect(find.text('Staff Sales Commission'), findsOneWidget);

        // 3 side-by-side summary cards + Pie chart on the right (no bar graph on dashboard).
        expect(find.text('Total Commission Earned'), findsOneWidget);
        expect(find.text('Staff Commission'), findsOneWidget);
        expect(find.text('Commission Orders'), findsOneWidget);
        expect(find.byType(StaffCommissionPieChart), findsOneWidget);
        expect(find.byType(SalesCommissionComboChart), findsNothing);
        expect(find.text('waiter_ravi'), findsWidgets);
        expect(find.text('cashier_anu'), findsWidgets);

        // Date filter dropdown contains only the 4 required presets.
        await tester.tap(
          find.byKey(const ValueKey('commission_date_filter_dropdown')),
        );
        await tester.pumpAndSettle();
        expect(find.text('Yesterday'), findsOneWidget);
        expect(find.text('Last 7 Days'), findsOneWidget);
        expect(find.text('Custom Date'), findsOneWidget);
        expect(find.text('Last 30 Days'), findsNothing);
        expect(find.text('All Time'), findsNothing);

        // Select Yesterday triggers reload.
        await tester.tap(find.text('Yesterday').last);
        await tester.pumpAndSettle();
        expect(summaryCalls, 2);

        // Select Custom Date opens existing CompactDateRangePickerPopup.
        await tester.tap(
          find.byKey(const ValueKey('commission_date_filter_dropdown')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Custom Date').last);
        await tester.pumpAndSettle();
        expect(find.byType(CompactDateRangePickerPopup), findsOneWidget);
        // Dismiss picker cleanly via close button.
        await tester.tap(find.byIcon(Icons.close_rounded).first);
        await tester.pumpAndSettle();

        // Click View Details for waiter_ravi -> renders INSIDE right pane (Sidebar stays!).
        await tester.tap(find.text('View Details').first);
        await tester.pumpAndSettle();

        expect(find.byType(SidebarWidget), findsOneWidget);
        expect(find.byType(StaffCommissionDetailsScreen), findsOneWidget);
        expect(find.text('Staff Sales Commission'), findsOneWidget);
        expect(requestedDetailsUserIds, contains(7));

        // No inline Order Commission Details panel below Staff Orders table!
        expect(
          find.text('Order #ORD-0091 – Commission Details'),
          findsNothing,
        );
        expect(find.textContaining('Staff Orders'), findsOneWidget);
        expect(
          find.text('Staff Commission Overview (Last 7 Days)'),
          findsOneWidget,
        );
        expect(find.byType(SalesCommissionComboChart), findsOneWidget);

        // Clicking View opens modal popup scoped to waiter_ravi & Order #ORD-0091.
        await tester.tap(find.text('View').first);
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);
        expect(
          find.text('Order #ORD-0091 – Staff Commission Details'),
          findsOneWidget,
        );
        expect(find.text('Item / Source'), findsOneWidget);
        expect(find.text('Commission Name'), findsOneWidget);
        expect(find.text('Amount'), findsOneWidget);

        // Table header uses light green background.
        final dialogTable = tester.widget<Table>(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(Table),
          ),
        );
        final headerDecor = dialogTable.children.first.decoration as BoxDecoration;
        expect(headerDecor.color, AppConstants.posGreenLight);

        expect(find.text('Special Platter'), findsOneWidget);
        expect(find.text('VIP Combos'), findsOneWidget);
        expect(find.text('Staff Commission'), findsOneWidget);
        expect(find.textContaining('product_group'), findsNothing);
        expect(find.textContaining('category_group'), findsNothing);
        expect(find.textContaining('business_config'), findsNothing);
        expect(find.text('Dessert Box'), findsNothing);

        // Close popup.
        await tester.tap(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.text('Close'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);

        // Return inside right pane to Sales Commission Dashboard (Sidebar remains!).
        await tester.tap(find.byTooltip('Back to Staff Sales Commission'));
        await tester.pumpAndSettle();
        expect(find.byType(SidebarWidget), findsOneWidget);
        expect(find.byType(StaffCommissionDetailsScreen), findsNothing);

        // Open cashier_anu details and verify staff isolation + Business/Staff names.
        await tester.tap(find.text('View Details').at(1));
        await tester.pumpAndSettle();
        expect(requestedDetailsUserIds, contains(8));
        expect(find.text('#3005'), findsOneWidget);
        expect(find.text('#ORD-0091'), findsNothing);

        await tester.tap(find.text('View').first);
        await tester.pumpAndSettle();
        expect(
          find.text('Order #3005 – Staff Commission Details'),
          findsOneWidget,
        );
        expect(find.text('Dessert Box'), findsOneWidget);
        expect(find.text('Order Rule'), findsOneWidget);
        expect(find.text('Staff Commission'), findsOneWidget);
        expect(find.text('Business Commission'), findsOneWidget);
        expect(find.textContaining('business_config'), findsNothing);
        expect(find.text('Special Platter'), findsNothing);
      },
    );

    testWidgets(
      'Dashboard and Details screens render cleanly on narrow viewport without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(520, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SalesCommissionService.instance.client = MockClient((req) async {
          if (req.url.path.endsWith('/api/sales-commission/staff-summary')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'business_id': '988',
                'total_commission_amount': 15.5,
                'staff': [
                  {
                    'user_id': 3,
                    'username': 'sivan',
                    'role': 'Admin',
                    'status': 'Active',
                    'sales_commission_percentage': 0.75,
                    'order_count': 2,
                    'product_based_commission_earned': 7.5,
                    'fixed_amount_commission_earned': 0.0,
                    'percentage_based_commission_earned': 8.0,
                    'total_commission_amount': 15.5,
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.path.endsWith('/api/sales-commission/staff/3/details')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'staff': {
                  'user_id': 3,
                  'username': 'sivan',
                  'role': 'Admin',
                  'status': 'Active',
                  'sales_commission_percentage': 0.75,
                },
                'summary': {
                  'order_count': 2,
                  'product_based_commission_earned': 7.5,
                  'fixed_amount_commission_earned': 0.0,
                  'percentage_based_commission_earned': 8.0,
                  'total_commission_earned': 15.5,
                },
                'entries': [
                  {
                    'id': 11,
                    'order_id': 10045,
                    'order_number': '10045',
                    'order_type': 'DineIn',
                    'order_grand_total': 450.0,
                    'product_name': 'Grill Platter',
                    'rule_source': 'product_group',
                    'commission_type': 'Fixed',
                    'configured_value': 7.5,
                    'eligible_amount': 450.0,
                    'commission_amount': 7.5,
                    'created_at': DateTime.now().toIso8601String(),
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'success': false}), 404);
        });

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(body: SalesCommissionScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('sivan'), findsWidgets);

        await tester.ensureVisible(find.text('View Details'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('View Details'));
        await tester.pumpAndSettle();

        expect(find.byType(StaffCommissionDetailsScreen), findsOneWidget);
        await tester.ensureVisible(find.text('#10045'));
        expect(find.text('#10045'), findsOneWidget);

        await tester.ensureVisible(find.text('View'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('View'));
        await tester.pumpAndSettle();
        expect(
          find.text('Order #10045 – Staff Commission Details'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
