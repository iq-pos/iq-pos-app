import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/receipt_routing_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/screens/cash_shifts_screen.dart';
import 'package:flutter_frontend/screens/sales_history_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/widgets/receipt_preview_dialog.dart';

const _primaryTerminal = TerminalModel(
  id: 3,
  businessId: '988',
  terminalName: 'Main Counter POS',
  terminalCode: 'POS-01',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: true,
);

Map<String, dynamic> _shiftSummaryPayload({
  required int shiftId,
  required String shiftNumber,
  int terminalId = 3,
  String terminalName = 'Main Counter POS',
}) {
  return {
    'success': true,
    'summary': {
      'id': shiftId,
      'shift_number': shiftNumber,
      'business_id': '988',
      'terminal_id': terminalId,
      'terminal_name': terminalName,
      'terminal_type': 'Primary',
      'opened_by': 'santhosh',
      'opened_by_username': 'santhosh',
      'status': 'Open',
      'opened_at': '2026-11-28T04:00:00.000Z',
      'opening_float': 1000.0,
      'total_cash_in': 0.0,
      'total_cash_out': 0.0,
      'cash_sales': 500.0,
      'card_sales': 0.0,
      'upi_sales': 0.0,
      'other_sales': 0.0,
      'cash_refunds': 0.0,
      'expected_cash': 1500.0,
      'z_report_revenue': {
        'gross_sales': 500.0,
        'discount': 0.0,
        'coupons': 0.0,
        'gst': 0.0,
        'net_sales': 500.0,
        'round_off': 0.0,
        'round_up': 0.0,
        'round_down': 0.0,
        'total_collection': 500.0,
      },
    },
  };
}

Map<String, dynamic> _sampleOrderMap() {
  return {
    'id': 101,
    'order_number': 'ORD-9999',
    'order_status': 'Completed',
    'order_type': 'DineIn',
    'table_id': 1,
    'table_name': 'Table 1',
    'payment_method': 'Cash',
    'subtotal': 100.0,
    'discount_amount': 0.0,
    'tax_amount': 5.0,
    'tax_percentage': 5.0,
    'grand_total': 105.0,
    'created_at': '2026-11-28 14:00:00',
    'items': [
      {
        'id': 201,
        'order_id': 101,
        'product_id': 11,
        'product_name': 'Bubble Tea',
        'quantity': 1,
        'price': 100.0,
        'line_total': 100.0,
        'total': 100.0,
      },
    ],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    OrderSqlite.instance.skipDbOpenForTest = true;
    await OrderSqlite.instance.clear();
  });

  tearDown(() async {
    PrinterService.reportPrintDispatcherOverride = null;
    PrinterService.instance.sendReceiptOverride = null;
    PrinterService.instance.resetMigrationCache();
    PrinterService.instance.resetPrinterGroupsCache();
    CashFloatService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
    BusinessModuleService.instance.resetToDefault();
    await OrderSqlite.instance.clear();
    OrderSqlite.instance.skipDbOpenForTest = false;
    await TerminalService.instance.clearTerminal();
  });

  group('Cash Register Shift – Print Button Loading Indicator (Dark Theme Visibility)', () {
    void installCashShiftMocks({required Completer<void> Function() currentPrintGate}) {
      final today = DateTime.now().toIso8601String().split('T').first;
      final openShiftMap = {
        'id': 16,
        'shift_number': 'SHIFT-ACTIVE-016',
        'business_id': '988',
        'terminal_id': 3,
        'terminal_name': 'Main Counter POS',
        'terminal_type': 'Primary',
        'opened_by_user_id': 19,
        'opened_by_username': 'santhosh',
        'status': 'Open',
        'opened_at': '${today}T03:50:51.000Z',
        'opening_float': '1000.00',
        'total_cash_in': '0.00',
        'total_cash_out': '0.00',
        'total_cash_sales': '500.00',
        'total_cash_refunds': '0.00',
        'expected_cash': '1500.00',
      };
      final closedShiftMap = {
        'id': 15,
        'shift_number': 'SHIFT-HIST-015',
        'business_id': '988',
        'terminal_id': 3,
        'terminal_name': 'Main Counter POS',
        'terminal_type': 'Primary',
        'opened_by_user_id': 19,
        'opened_by_username': 'santhosh',
        'closed_by_user_id': 19,
        'closed_by_username': 'santhosh',
        'status': 'Closed',
        'opened_at': '${today}T01:00:00.000Z',
        'closed_at': '${today}T03:30:00.000Z',
        'opening_float': '500.00',
        'total_cash_in': '0.00',
        'total_cash_out': '0.00',
        'total_cash_sales': '300.00',
        'total_cash_refunds': '0.00',
        'expected_cash': '800.00',
        'actual_cash': '800.00',
        'discrepancy': '0.00',
      };

      final client = MockClient((req) async {
        final path = req.url.path;

        if (path.endsWith('/api/cash-float/status')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'isOpen': true,
              'activeShift': openShiftMap,
              'primaryTerminal': {
                'id': 3,
                'terminal_name': 'Main Counter POS',
                'terminal_code': 'POS-01',
                'terminal_type': 'Primary',
                'status': 'Active',
              },
            }),
            200,
          );
        }

        if (path.endsWith('/api/cash-float/current')) {
          return http.Response(
            jsonEncode({'success': true, 'isOpen': true, 'shift': openShiftMap}),
            200,
          );
        }

        if (path.endsWith('/api/cash-float/shifts')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'total': 2,
              'page': 1,
              'limit': 100,
              'shifts': [openShiftMap, closedShiftMap],
            }),
            200,
          );
        }

        if (path.endsWith('/api/cash-float/summary/16')) {
          return http.Response(
            jsonEncode(_shiftSummaryPayload(shiftId: 16, shiftNumber: 'SHIFT-ACTIVE-016')),
            200,
          );
        }

        if (path.endsWith('/api/cash-float/summary/15')) {
          return http.Response(
            jsonEncode(_shiftSummaryPayload(shiftId: 15, shiftNumber: 'SHIFT-HIST-015')),
            200,
          );
        }

        if (path.endsWith('/api/cash-float/shifts/16') ||
            path.endsWith('/api/cash-float/shifts/15')) {
          final is16 = path.endsWith('/16');
          final shiftMap = is16 ? openShiftMap : closedShiftMap;
          return http.Response(
            jsonEncode({
              'success': true,
              'shift': shiftMap,
              'summary': _shiftSummaryPayload(
                shiftId: is16 ? 16 : 15,
                shiftNumber: is16 ? 'SHIFT-ACTIVE-016' : 'SHIFT-HIST-015',
              )['summary'],
              'transactions': [],
              'orders': [],
              'refunds': [],
            }),
            200,
          );
        }

        if (path.endsWith('/api/cash-float/daily-consolidated')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'date': today,
              'total_shifts': 2,
              'closed_shifts_count': 1,
              'summary': {
                'total_opening_float': 1500,
                'total_cash_in': 0,
                'total_cash_out': 0,
                'total_cash_sales': 800,
                'total_cash_refunds': 0,
                'total_card_sales': 0,
                'total_upi_sales': 0,
                'total_expected_cash': 2300,
                'total_actual_cash': 800,
                'total_discrepancy': 0,
              },
              'shifts': [openShiftMap, closedShiftMap],
            }),
            200,
          );
        }

        if (path.endsWith('/api/cash-float/terminal-report')) {
          final term3 = {
            'terminal_id': 3,
            'terminal_name': 'Main Counter POS',
            'terminal_code': 'POS-01',
            'terminal_type': 'Primary',
            'status': 'Active',
            'print_receipt': 1,
            'summary': {
              'shift_count': 2,
              'evaluated_shifts_count': 2,
              'order_count': 1,
              'refund_count': 0,
              'movement_count': 0,
              'opening_float': 1000.0,
              'cash_in': 0.0,
              'cash_out': 0.0,
              'cash_sales': 500.0,
              'cash_order_count': 1,
              'non_cash_sales': 0.0,
              'non_cash_order_count': 0,
              'total_refunds': 0.0,
              'expected_cash': 1500.0,
              'gross_sales': 500.0,
              'net_sales': 500.0,
              'payment_breakdown': [],
            },
            'shifts': [openShiftMap],
          };
          return http.Response(
            jsonEncode({
              'success': true,
              'date': today,
              'startDate': today,
              'endDate': today,
              'terminals': [term3],
              'selected_terminal': term3,
              'shifts': [openShiftMap],
              'transactions': [],
              'orders': [],
              'refunds': [],
            }),
            200,
          );
        }

        if (path.endsWith('/api/terminals')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'terminals': [
                {
                  'id': 3,
                  'business_id': '988',
                  'terminal_name': 'Main Counter POS',
                  'terminal_code': 'POS-01',
                  'terminal_type': 'Primary',
                  'status': 'Active',
                  'print_receipt': 1,
                },
              ],
            }),
            200,
          );
        }

        return http.Response(jsonEncode({'success': true}), 200);
      });

      CashFloatService.instance.client = client;
      TerminalService.instance.client = client;

      PrinterService.reportPrintDispatcherOverride = (printer, buffer) async {
        await currentPrintGate().future;
      };
    }

    testWidgets(
      'All four CashShiftsScreen report tabs and breakdown dialog keep visible loader inside print button while printing',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1400, 950);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        SharedPreferences.setMockInitialValues({
          AppConstants.prefTerminal: _primaryTerminal.toJsonString(),
        });
        PrinterService.instance.resetMigrationCache();
        await TerminalService.instance.loadStoredTerminal();
        await PrinterService.instance.create(
          printerName: 'Shift Report USB',
          connectionType: 'usb',
          usbDeviceKey: 'Shift Report USB',
          printReports: true,
        );

        var gate = Completer<void>();
        installCashShiftMocks(currentPrintGate: () => gate);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const CashShiftsScreen(),
          ),
        );
        await tester.pumpAndSettle();

        // 1. Tab 0: Active Shift -> 'Reprint Z-Report'
        final activeBtnFinder = find.widgetWithText(ElevatedButton, 'Reprint Z-Report');
        expect(activeBtnFinder, findsWidgets);
        await tester.tap(activeBtnFinder.first);
        await tester.pump();
        await tester.pump();

        final printingBtn = find.widgetWithText(ElevatedButton, 'Printing...');
        expect(printingBtn, findsWidgets);
        expect(
          find.descendant(of: printingBtn.first, matching: find.byType(CircularProgressIndicator)),
          findsOneWidget,
        );
        final elevated = tester.widget<ElevatedButton>(printingBtn.first);
        expect(
          elevated.style?.backgroundColor?.resolve({WidgetState.disabled}),
          AppConstants.posGreen.withValues(alpha: 0.85),
        );
        expect(
          elevated.style?.foregroundColor?.resolve({WidgetState.disabled}),
          Colors.white,
        );

        gate.complete();
        await tester.pumpAndSettle();
        expect(find.widgetWithText(ElevatedButton, 'Reprint Z-Report'), findsWidgets);

        // 2. Tab 1: Shift History -> 'Reprint Z-Report' + Breakdown dialog 'Print Z-Report'
        await tester.tap(find.text('Shift History'));
        await tester.pumpAndSettle();

        gate = Completer<void>();
        final histBtn = find.widgetWithText(ElevatedButton, 'Reprint Z-Report').last;
        await tester.ensureVisible(histBtn);
        await tester.tap(histBtn);
        await tester.pump();
        await tester.pump();

        final histPrinting = find.widgetWithText(ElevatedButton, 'Printing...');
        expect(histPrinting, findsOneWidget);
        expect(
          find.descendant(of: histPrinting, matching: find.byType(CircularProgressIndicator)),
          findsOneWidget,
        );
        gate.complete();
        await tester.pumpAndSettle();

        // Open Shift Breakdown modal -> test 'Print Z-Report' OutlinedButton
        await tester.tap(find.text('View Breakdown & Transactions').first);
        await tester.pumpAndSettle();
        gate = Completer<void>();
        final modalPrintBtn = find.widgetWithText(OutlinedButton, 'Print Z-Report');
        expect(modalPrintBtn, findsOneWidget);
        await tester.tap(modalPrintBtn);
        await tester.pump();
        await tester.pump();

        final modalPrintingBtn = find.widgetWithText(OutlinedButton, 'Printing...');
        expect(modalPrintingBtn, findsOneWidget);
        expect(
          find.descendant(of: modalPrintingBtn, matching: find.byType(CircularProgressIndicator)),
          findsOneWidget,
        );
        final outlined = tester.widget<OutlinedButton>(modalPrintingBtn);
        expect(
          outlined.style?.backgroundColor?.resolve({WidgetState.disabled}),
          Colors.white,
        );
        expect(
          outlined.style?.foregroundColor?.resolve({WidgetState.disabled}),
          AppConstants.posGreenDark,
        );

        gate.complete();
        await tester.pumpAndSettle();
        expect(find.widgetWithText(OutlinedButton, 'Print Z-Report'), findsOneWidget);
        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        // 3. Tab 2: Daily Consolidated Report -> header button + row IconButton
        await tester.tap(find.text('Daily Consolidated Report'));
        await tester.pumpAndSettle();

        gate = Completer<void>();
        final dailyHeaderBtn =
            find.widgetWithText(ElevatedButton, 'Print Daily Consolidated Report');
        expect(dailyHeaderBtn, findsOneWidget);
        await tester.tap(dailyHeaderBtn);
        await tester.pump();
        await tester.pump();

        final dailyPrintingBtn = find.widgetWithText(ElevatedButton, 'Printing...');
        expect(dailyPrintingBtn, findsOneWidget);
        expect(
          find.descendant(of: dailyPrintingBtn, matching: find.byType(CircularProgressIndicator)),
          findsOneWidget,
        );
        final dailyElevated = tester.widget<ElevatedButton>(dailyPrintingBtn);
        expect(
          dailyElevated.style?.backgroundColor?.resolve({WidgetState.disabled}),
          AppConstants.posGreen.withValues(alpha: 0.85),
        );
        gate.complete();
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(ElevatedButton, 'Print Daily Consolidated Report'),
          findsOneWidget,
        );

        // Daily row print icon loader
        gate = Completer<void>();
        final rowReprintTooltip = find.byTooltip('Reprint Z-Report').first;
        await tester.ensureVisible(rowReprintTooltip);
        await tester.tap(rowReprintTooltip);
        await tester.pump();
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsWidgets);
        gate.complete();
        await tester.pumpAndSettle();

        // 4. Tab 3: Terminal Shift Report -> row IconButton('Print Terminal Z-Report')
        await tester.tap(find.text('Terminal Shift Report'));
        await tester.pumpAndSettle();

        gate = Completer<void>();
        final terminalPrintIcon = find.byTooltip('Print Terminal Z-Report').first;
        await tester.ensureVisible(terminalPrintIcon);
        await tester.tap(terminalPrintIcon);
        await tester.pump();
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsWidgets);
        gate.complete();
        await tester.pumpAndSettle();
        expect(find.byTooltip('Print Terminal Z-Report'), findsWidgets);
      },
    );
  });

  group('Sales History – Order Details Print Receipt Selection', () {
    late List<ReceiptData> dispatchedPayloads;
    late List<String> claimKitchenUrls;

    Future<void> pumpSalesHistoryAndTapPrint(
      WidgetTester tester, {
      required bool orderEnabled,
      required bool kitchenEnabled,
    }) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      dispatchedPayloads = [];
      claimKitchenUrls = [];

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

      SharedPreferences.setMockInitialValues({
        AppConstants.prefTerminal: _primaryTerminal.toJsonString(),
      });
      PrinterService.instance.resetMigrationCache();
      await TerminalService.instance.loadStoredTerminal();

      final order = _sampleOrderMap();
      final mockClient = MockClient((req) async {
        final url = req.url.toString();
        if (url.contains('claim-kitchen-print')) {
          claimKitchenUrls.add(url);
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'orders': [order],
            'order': order,
            'total': 1,
          }),
          200,
        );
      });
      OrderService.instance.client = mockClient;

      await PrinterService.instance.create(
        printerName: 'POS USB Printer',
        connectionType: 'usb',
        usbDeviceKey: 'POS USB Printer',
      );
      final printers = await PrinterService.instance.list();
      final printerId = printers.single.id;
      await PrinterService.instance.setPrinterRole(printerId, ReceiptRole.orderReceipt, orderEnabled);
      await PrinterService.instance.setPrinterRole(printerId, ReceiptRole.kitchenReceipt, kitchenEnabled);

      PrinterService.instance.sendReceiptOverride = (printer, payload) async {
        dispatchedPayloads.add(payload);
      };

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SalesHistoryScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('#ORD-9999'));
      await tester.pumpAndSettle();

      final printBtn = find.widgetWithText(ElevatedButton, 'Print Receipt');
      expect(printBtn, findsOneWidget);
      await tester.tap(printBtn);
      await tester.pumpAndSettle();
    }

    testWidgets('Order Receipt only enabled: prints Order Receipt directly without popup', (tester) async {
      await pumpSalesHistoryAndTapPrint(
        tester,
        orderEnabled: true,
        kitchenEnabled: false,
      );

      expect(find.text('Select Receipt to Print'), findsNothing);
      expect(find.byType(ReceiptPreviewDialog), findsOneWidget);
      expect(
        dispatchedPayloads.where((d) => d.document == PrintDocument.receipt).length,
        1,
      );
      expect(
        dispatchedPayloads.where((d) => d.document == PrintDocument.kitchenTicket).length,
        0,
      );
    });

    testWidgets('Kitchen Receipt only enabled: reprints Kitchen Receipt directly without popup or preview', (tester) async {
      await pumpSalesHistoryAndTapPrint(
        tester,
        orderEnabled: false,
        kitchenEnabled: true,
      );

      expect(find.text('Select Receipt to Print'), findsNothing);
      expect(find.byType(ReceiptPreviewDialog), findsNothing);
      expect(claimKitchenUrls, isEmpty);
      expect(
        dispatchedPayloads.where((d) => d.document == PrintDocument.kitchenTicket).length,
        1,
      );
      expect(
        dispatchedPayloads.where((d) => d.document == PrintDocument.receipt).length,
        0,
      );
    });

    testWidgets('Both enabled: displays popup with 3 options and prints Order Receipt when selected', (tester) async {
      await pumpSalesHistoryAndTapPrint(
        tester,
        orderEnabled: true,
        kitchenEnabled: true,
      );

      expect(find.text('Select Receipt to Print'), findsOneWidget);
      expect(find.text('Order Receipt'), findsOneWidget);
      expect(find.text('Kitchen Receipt'), findsOneWidget);
      expect(find.text('Both Receipts'), findsOneWidget);

      await tester.tap(find.text('Order Receipt'));
      await tester.pumpAndSettle();

      expect(find.byType(ReceiptPreviewDialog), findsOneWidget);
      expect(
        dispatchedPayloads.where((d) => d.document == PrintDocument.receipt).length,
        1,
      );
      expect(
        dispatchedPayloads.where((d) => d.document == PrintDocument.kitchenTicket).length,
        0,
      );
    });

    testWidgets('Both enabled: prints Kitchen Receipt only when Kitchen Receipt option selected', (tester) async {
      await pumpSalesHistoryAndTapPrint(
        tester,
        orderEnabled: true,
        kitchenEnabled: true,
      );

      expect(find.text('Select Receipt to Print'), findsOneWidget);
      await tester.tap(find.text('Kitchen Receipt'));
      await tester.pumpAndSettle();

      expect(find.byType(ReceiptPreviewDialog), findsNothing);
      expect(claimKitchenUrls, isEmpty);
      expect(
        dispatchedPayloads.where((d) => d.document == PrintDocument.kitchenTicket).length,
        1,
      );
      expect(
        dispatchedPayloads.where((d) => d.document == PrintDocument.receipt).length,
        0,
      );
    });

    testWidgets('Both enabled: prints Both Receipts when Both Receipts option selected', (tester) async {
      await pumpSalesHistoryAndTapPrint(
        tester,
        orderEnabled: true,
        kitchenEnabled: true,
      );

      expect(find.text('Select Receipt to Print'), findsOneWidget);
      await tester.tap(find.text('Both Receipts'));
      await tester.pumpAndSettle();

      expect(find.byType(ReceiptPreviewDialog), findsOneWidget);
      expect(claimKitchenUrls, isEmpty);
      expect(
        dispatchedPayloads.where((d) => d.document == PrintDocument.receipt).length,
        1,
      );
      expect(
        dispatchedPayloads.where((d) => d.document == PrintDocument.kitchenTicket).length,
        1,
      );
    });
  });
}
