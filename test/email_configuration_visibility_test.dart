import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/pdf_viewer_screen.dart';
import 'package:flutter_frontend/screens/reports_folder_screen.dart';
import 'package:flutter_frontend/screens/sales_history_screen.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/report_email_service.dart';
import 'package:flutter_frontend/services/report_storage_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _testUser = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Restaurant',
  username: 'admin',
  email: 'admin@restaurant.com',
  phone: '9876543210',
  industry: 'Restaurant',
  role: 'Admin',
);

const _testTerminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'Main Terminal',
  terminalCode: 'T-01',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: false,
);

Map<String, dynamic> _mockOrderMap() => <String, dynamic>{
      'id': 101,
      'order_number': 'ORD-1001',
      'order_type': 'QuickSale',
      'order_status': 'Completed',
      'refund_status': 'No Refund',
      'total_refunded_amount': 0.0,
      'payment_method': 'Cash',
      'subtotal': 500.0,
      'discount_amount': 0.0,
      'tax_amount': 25.0,
      'tax_percentage': 5.0,
      'grand_total': 525.0,
      'created_at': '2026-11-20T10:00:00.000Z',
      'items': [
        {
          'id': 1,
          'product_name': 'Burger',
          'quantity': 2,
          'unit_price': 250.0,
          'price': 500.0,
        },
      ],
    };

MockClient _buildMockClient() {
  final order = _mockOrderMap();
  return MockClient((request) async {
    final path = request.url.path;

    if (path.endsWith('/api/orders/stats')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'stats': {'all': 1, 'completed': 1, 'pending': 0, 'cancelled': 0},
        }),
        200,
      );
    }

    if (path.endsWith('/api/orders')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'orders': [order],
          'pagination': {'total': 1, 'page': 1, 'totalPages': 1},
        }),
        200,
      );
    }

    if (path.contains('/api/orders/')) {
      return http.Response(
        jsonEncode({'success': true, 'order': order}),
        200,
      );
    }

    return http.Response(
      jsonEncode({
        'success': true,
        'settings': {
          'tax_percentage': '5.0',
          'product_grid_columns': '4',
          'ods_card_grid_columns': '4',
          'kds_card_grid_columns': '1',
          'kds_orientation': 'Vertical',
          'round_off_enabled': 'true',
          'round_off_type': 'Round Up',
          'round_off_value': '0.05',
          'show_product_images': 'true',
          'register_with_password': 'false',
          'smart_ordering_base_url': 'https://iq-smart-ordering.vercel.app',
          'report_recipient_email': 'manager@restaurant.com',
        },
        'floors': [],
        'tables': [],
      }),
      200,
    );
  });
}

Future<void> _setupEnv(MockClient client) async {
  SharedPreferences.setMockInitialValues({
    AppConstants.prefToken: 'test-token',
    AppConstants.prefUser: jsonEncode(_testUser.toJson()),
    AppConstants.prefTerminal: jsonEncode(_testTerminal.toJson()),
  });
  PrinterService.instance.resetMigrationCache();
  await TerminalService.instance.loadStoredTerminal();
  CashFloatService.instance.isOpen.value = true;
  CashFloatService.instance.client = client;
  TerminalService.instance.client = client;
  OrderService.instance.client = client;
  SettingsService.instance.client = client;
  FloorTableService.instance.client = client;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late Directory tempDir;

  setUp(() {
    SettingsService.setMockSqliteDb(null);
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('email_visibility_test_');
    ReportStorageService.rootOverride = tempDir.path;
  });

  tearDown(() {
    BusinessModuleService.instance.resetToDefault();
    ReportStorageService.rootOverride = null;
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Email Configuration - Send Email Button Visibility Tests', () {
    test('1. By default, Send Email is disabled in ReportEmailService', () async {
      final isEnabled = await ReportEmailService.instance.isSendEmailEnabled();
      expect(isEnabled, isFalse);
      expect(ReportEmailService.instance.isEmailEnabledNotifier.value, isFalse);
    });

    testWidgets('2. Settings -> Email Configuration displays Enable Send Email toggle and persists on save', (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleEmailConfiguration: true,
        ),
      );
      await _setupEnv(_buildMockClient());
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 2800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      Future<void> settleScreen({int ticks = 15}) async {
        await tester.pump();
        for (var i = 0; i < ticks; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }
        tester.takeException();
      }

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(initialCategory: SettingsCategory.emailSettings),
          ),
        ),
      );
      await settleScreen();

      // Verify category title is 'Email Configuration'
      expect(find.text('Email Configuration'), findsWidgets);

      // Verify toggle label
      expect(find.text('Enable Send Email'), findsOneWidget);
      expect(find.textContaining('Disabled · Send Email buttons and options are hidden'), findsOneWidget);

      // Verify the switch is initially OFF (false)
      final switchFinder = find.byType(Switch);
      expect(switchFinder, findsOneWidget);
      final initialSwitch = tester.widget<Switch>(switchFinder);
      expect(initialSwitch.value, isFalse);

      // Toggle the switch ON
      await tester.tap(switchFinder);
      await settleScreen();

      // Verify active label appears
      expect(find.textContaining('Active · Send Email buttons are enabled'), findsOneWidget);

      // Save email configuration
      final saveBtn = find.widgetWithText(ElevatedButton, 'Save');
      expect(saveBtn, findsOneWidget);
      await tester.tap(saveBtn);
      await settleScreen();

      // Verify success feedback
      expect(find.text('Email configuration saved successfully.'), findsOneWidget);

      // Verify persisted state in service and SharedPreferences
      expect(await ReportEmailService.instance.isSendEmailEnabled(), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(AppConstants.prefEnableSendEmail), isTrue);
      await tester.pump(const Duration(seconds: 15));
    });

    testWidgets('3. Analytics -> Browse PDF hides Send Email option when disabled', (tester) async {
      // Ensure email is disabled
      await ReportEmailService.instance.setSendEmailEnabled(false);

      // Create a dummy PDF report file on disk inside reportsDirectory
      final reportsDir = await ReportStorageService.instance.getReportsDirectory();
      final pdfFile = File('${reportsDir.path}/Sales_Report_2026-11-20.pdf');
      pdfFile.writeAsBytesSync([0x25, 0x50, 0x44, 0x46, 0x2D]); // %PDF-

      await tester.pumpWidget(
        const MaterialApp(
          home: ReportsFolderScreen(),
        ),
      );
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();

      // The PDF report row is displayed
      expect(find.text('Sales_Report_2026-11-20.pdf'), findsOneWidget);
      expect(find.text('View PDF'), findsOneWidget);

      // The Send Email option MUST be hidden
      expect(find.text('Send Email'), findsNothing);
      expect(find.text('Send Report'), findsNothing);
    });

    testWidgets('4. Analytics -> Browse PDF displays Send Email option when enabled', (tester) async {
      // Enable Send Email in Email Configuration
      await ReportEmailService.instance.setSendEmailEnabled(true);

      // Create a dummy PDF report file on disk inside reportsDirectory
      final reportsDir = await ReportStorageService.instance.getReportsDirectory();
      final pdfFile = File('${reportsDir.path}/Analytics_Report_2026-11-20.pdf');
      pdfFile.writeAsBytesSync([0x25, 0x50, 0x44, 0x46, 0x2D]); // %PDF-

      await tester.pumpWidget(
        const MaterialApp(
          home: ReportsFolderScreen(),
        ),
      );
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 200));
      });
      await tester.pumpAndSettle();

      // The PDF report row is displayed
      expect(find.text('Analytics_Report_2026-11-20.pdf'), findsOneWidget);
      expect(find.text('View PDF'), findsOneWidget);

      // The Send Email option MUST be visible
      expect(find.text('Send Email'), findsOneWidget);
    });

    testWidgets('5. PdfViewerScreen displays Send Email button only when callback is provided (enabled)', (tester) async {
      final dummyPdf = File('${tempDir.path}/view_test.pdf')..writeAsStringSync('%PDF-dummy');
      var emailSent = false;

      // When enabled (onSendEmail is passed)
      await tester.pumpWidget(
        MaterialApp(
          home: PdfViewerScreen(
            filePath: dummyPdf.path,
            title: 'Test View.pdf',
            onSendEmail: () => emailSent = true,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Send Email'), findsOneWidget);
      await tester.tap(find.text('Send Email'));
      await tester.pump();
      expect(emailSent, isTrue);

      // When disabled (onSendEmail is null)
      await tester.pumpWidget(
        MaterialApp(
          home: PdfViewerScreen(
            filePath: dummyPdf.path,
            title: 'Test View.pdf',
            onSendEmail: null,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Send Email'), findsNothing);
    });

    testWidgets('6. Sales History -> Order Receipt hides Send Email button when disabled', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final client = _buildMockClient();
      await _setupEnv(client);
      await ReportEmailService.instance.setSendEmailEnabled(false);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SalesHistoryScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Open Order Details modal for #ORD-1001
      await tester.tap(find.text('#ORD-1001'));
      await tester.pumpAndSettle();

      expect(find.text('Order Details — #ORD-1001'), findsOneWidget);
      expect(find.text('Print Receipt'), findsOneWidget);

      // Send Email button MUST be hidden completely
      expect(find.text('Send Email'), findsNothing);
      expect(find.text('Send PDF'), findsNothing);
    });

    testWidgets('7. Sales History -> Order Receipt displays Send Email button when enabled', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final client = _buildMockClient();
      await _setupEnv(client);
      await ReportEmailService.instance.setSendEmailEnabled(true);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SalesHistoryScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Open Order Details modal for #ORD-1001
      await tester.tap(find.text('#ORD-1001'));
      await tester.pumpAndSettle();

      expect(find.text('Order Details — #ORD-1001'), findsOneWidget);
      expect(find.text('Print Receipt'), findsOneWidget);

      // Send Email button MUST be displayed
      expect(find.text('Send Email'), findsOneWidget);
    });
  });
}
