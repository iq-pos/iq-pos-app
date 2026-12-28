import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/printing/inbuilt_printer.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/receipt_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/widgets/receipt_preview_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final loggedInUser = UserModel(
    id: 7,
    businessId: '001',
    username: 'Santhosh',
    email: 'santhosh@iqpos.test',
    role: 'Admin',
  );

  Map<String, dynamic> lanPrinterRow({int id = 1}) => {
        'id': id,
        'printer_name': 'Counter LAN',
        'connection_type': 'lan',
        'ip_address': '192.168.1.50',
        'port': 9100,
        'paper_size': 'mm80',
        'is_default': 1,
        'is_enabled': 1,
        'order_receipt_enabled': 1,
        'kitchen_receipt_enabled': 1,
        'print_reports': 0,
      };

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    PrinterSqlite.useInMemoryOnlyForTests = true;
    await PrinterSqlite.instance.resetForTests();
    InbuiltPrinterManager.instance.resetForTesting();
    PrinterService.instance.resetMigrationCache();
    PrinterService.instance.resetPrinterGroupsCache();
    PrinterService.instance.sendReceiptOverride = null;
    PrinterService.instance.sendLabelOverride = null;
    InbuiltPrinterManager.instance.detectOverride = () async =>
        const InbuiltPrinterInfo(detected: false, initialized: false);
    InbuiltPrinterManager.instance.printRawOverride = null;

    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: '001',
        moduleDineIn: true,
        moduleQuickSale: true,
        modulePrinters: true,
        moduleBarcode: true,
      ),
    );

    SharedPreferences.setMockInitialValues({
      AppConstants.prefUser: loggedInUser.toJsonString(),
      'printer_settings': jsonEncode([lanPrinterRow()]),
      'printer_settings_next_id': 2,
      'printer_receipt_flags_migrated': true,
    });
  });

  tearDown(() async {
    SettingsService.setMockSqliteDb(null);
    PrinterService.instance.sendReceiptOverride = null;
    PrinterService.instance.sendLabelOverride = null;
    InbuiltPrinterManager.instance.detectOverride = null;
    InbuiltPrinterManager.instance.printRawOverride = null;
    await TerminalService.instance.clearTerminal();
    BusinessModuleService.instance.resetToDefault();
  });

  group('SettingsService local SQLite & SharedPreferences persistence', () {
    test('persists Print Receipt Settings locally and disables User Role whenever User Name is disabled',
        () async {
      ffi.sqfliteFfiInit();
      final db = await ffi.databaseFactoryFfi.openDatabase(ffi.inMemoryDatabasePath);
      await db.execute(
        'CREATE TABLE IF NOT EXISTS app_settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
      );
      addTearDown(() async {
        SettingsService.setMockSqliteDb(null);
        await db.close();
      });
      SettingsService.setMockSqliteDb(db);

      await SettingsService.instance.setOrderReceiptDisplaySettings(
        showUserName: true,
        showUserRole: true,
        showCustomerName: true,
        showProductWithModifier: true,
      );
      final enabledCfg =
          await SettingsService.instance.getOrderReceiptDisplaySettings();
      expect(enabledCfg.showUserName, isTrue);
      expect(enabledCfg.showUserRole, isTrue);
      expect(enabledCfg.showCustomerName, isTrue);
      expect(enabledCfg.showProductWithModifier, isTrue);

      await SettingsService.instance.setOrderReceiptDisplaySettings(
        showUserName: false,
        showUserRole: true,
        showCustomerName: true,
        showProductWithModifier: false,
      );
      final normalizedCfg =
          await SettingsService.instance.getOrderReceiptDisplaySettings();
      expect(normalizedCfg.showUserName, isFalse);
      expect(normalizedCfg.showUserRole, isFalse);
      expect(normalizedCfg.showCustomerName, isTrue);
      expect(normalizedCfg.showProductWithModifier, isFalse);
    });
  });

  group('Settings & POS Configuration — Print Receipt Settings card', () {
    testWidgets(
        'renders Print Receipt Settings in its own category separated from Grid Layout, enforces User Name -> User Role dependency, and saves locally',
        (tester) async {
      var httpPostCount = 0;
      final client = MockClient((request) async {
        if (request.method.toUpperCase() == 'POST') httpPostCount++;
        return http.Response(
          jsonEncode({'success': true, 'settings': {}, 'floors': [], 'tables': []}),
          200,
        );
      });
      SettingsService.instance.client = client;
      FloorTableService.instance.client = client;

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 1800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(initialCategory: SettingsCategory.printReceiptSettings),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Print Receipt Settings has its own dedicated navigation category
      expect(find.byKey(const ValueKey('nav_card_gridLayout')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav_card_printReceiptSettings')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav_card_syncSettings')), findsOneWidget);

      // Print Receipt Settings card appears alongside Label Printing Settings and Barcode Label Printing Settings, NOT inside Grid Layout
      expect(find.text('Save Grid Layout'), findsNothing);
      expect(find.text('Print Receipt Settings'), findsWidgets);
      expect(find.text('Label Printing Settings'), findsOneWidget);
      expect(find.text('Barcode Label Printing Settings'), findsOneWidget);

      // User Role toggle starts disabled while User Name is OFF
      final userNameSwitch = find.byKey(const Key('receipt_setting_user_name_switch'));
      final userRoleSwitch = find.byKey(const Key('receipt_setting_user_role_switch'));
      final customerNameSwitch =
          find.byKey(const Key('receipt_setting_customer_name_switch'));
      final productWithModifierSwitch =
          find.byKey(const Key('receipt_setting_product_with_modifier_switch'));
      expect(userNameSwitch, findsOneWidget);
      expect(userRoleSwitch, findsOneWidget);
      expect(customerNameSwitch, findsOneWidget);
      expect(productWithModifierSwitch, findsOneWidget);
      expect(tester.widget<Switch>(userRoleSwitch).onChanged, isNull);
      expect(tester.widget<Switch>(productWithModifierSwitch).value, isFalse);

      // Turn User Name ON -> User Role becomes enabled -> turn User Role, Customer Name & Product with Modifier ON
      await tester.tap(userNameSwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(userRoleSwitch).onChanged, isNotNull);

      await tester.tap(userRoleSwitch);
      await tester.tap(customerNameSwitch);
      await tester.tap(productWithModifierSwitch);
      await tester.pumpAndSettle();

      expect(find.text('Santhosh (Admin)'), findsOneWidget);
      expect(find.textContaining('Customer: Customer Name'), findsOneWidget);

      // Save locally without hitting backend HTTP
      final saveReceiptBtn =
          find.widgetWithText(ElevatedButton, 'Save Print Receipt Settings');
      await tester.ensureVisible(saveReceiptBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveReceiptBtn);
      await tester.pumpAndSettle();

      expect(httpPostCount, 0);
      final saved = await SettingsService.instance.getOrderReceiptDisplaySettings();
      expect(saved.showUserName, isTrue);
      expect(saved.showUserRole, isTrue);
      expect(saved.showCustomerName, isTrue);
      expect(saved.showProductWithModifier, isTrue);

      // Disabling User Name automatically disables and clears User Role (Product with Modifier stays ON)
      await tester.ensureVisible(userNameSwitch);
      await tester.pumpAndSettle();
      await tester.tap(userNameSwitch);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(userRoleSwitch).value, isFalse);
      expect(tester.widget<Switch>(userRoleSwitch).onChanged, isNull);

      await tester.ensureVisible(saveReceiptBtn);
      await tester.pumpAndSettle();
      await tester.tap(saveReceiptBtn);
      await tester.pumpAndSettle();

      final savedAfter = await SettingsService.instance.getOrderReceiptDisplaySettings();
      expect(savedAfter.showUserName, isFalse);
      expect(savedAfter.showUserRole, isFalse);
      expect(savedAfter.showProductWithModifier, isTrue);
      expect(savedAfter.showCustomerName, isTrue);
    });
  });

  group('Order Receipt ESC/POS & Preview formatting — User & Customer details', () {
    test('builds centered User Name / User Name (Role) and left-aligned Customer details above Date & Time',
        () async {
      const order = ReceiptOrder(
        orderNumber: 'ORD-100',
        orderType: 'DineIn',
        tableName: 'T-4',
        pax: 3,
        subtotal: 200,
        total: 200,
        customerName: 'Ravi Kumar',
        customerPhone: '9876543210',
      );
      const items = [
        ReceiptItem(cartItemId: 1, name: 'Veg Biryani', quantity: 1, lineTotal: 200),
      ];

      // 1. User Name + User Role + Customer Name enabled
      final bothBytes = await buildReceiptBuffer(
        const ReceiptData(
          businessName: 'Spice Garden',
          order: order,
          items: items,
          showUserNameOnReceipt: true,
          showUserRoleOnReceipt: true,
          showCustomerDetailsOnReceipt: true,
          receiptUserName: 'Santhosh',
          receiptUserRole: 'Admin',
        ),
      );
      final bothText = utf8.decode(bothBytes, allowMalformed: true);
      expect(bothText, contains('\x1b\x61\x01Santhosh (Admin)\n'));
      expect(bothText, contains('\x1b\x61\x00Customer: Ravi Kumar\n'));
      expect(bothText, contains('\x1b\x61\x00Phone: 9876543210\n'));
      expect(
        bothText.indexOf('Santhosh (Admin)'),
        lessThan(bothText.indexOf('Customer: Ravi Kumar')),
      );
      expect(
        bothText.indexOf('Phone: 9876543210'),
        lessThan(bothText.indexOf('Date: ')),
      );

      // 2. Only User Name enabled (Role OFF)
      final nameOnlyBytes = await buildReceiptBuffer(
        const ReceiptData(
          businessName: 'Spice Garden',
          order: order,
          items: items,
          showUserNameOnReceipt: true,
          showUserRoleOnReceipt: false,
          showCustomerDetailsOnReceipt: false,
          receiptUserName: 'Santhosh',
          receiptUserRole: 'Admin',
        ),
      );
      final nameOnlyText = utf8.decode(nameOnlyBytes, allowMalformed: true);
      expect(nameOnlyText, contains('\x1b\x61\x01Santhosh\n'));
      expect(nameOnlyText, isNot(contains('(Admin)')));
      expect(nameOnlyText, isNot(contains('Customer:')));
      expect(nameOnlyText, isNot(contains('Phone:')));

      // 3. User Name disabled -> hides both user name & role
      final userOffBytes = await buildReceiptBuffer(
        const ReceiptData(
          businessName: 'Spice Garden',
          order: order,
          items: items,
          showUserNameOnReceipt: false,
          showUserRoleOnReceipt: true,
          showCustomerDetailsOnReceipt: false,
          receiptUserName: 'Santhosh',
          receiptUserRole: 'Admin',
        ),
      );
      final userOffText = utf8.decode(userOffBytes, allowMalformed: true);
      expect(userOffText, isNot(contains('Santhosh')));
      expect(userOffText, isNot(contains('Admin')));
      expect(userOffText, isNot(contains('Customer:')));
    });

    test('PrinterService applies saved Print Receipt Settings to both Dine-In and Quick Sale Order Receipts',
        () async {
      await SettingsService.instance.setOrderReceiptDisplaySettings(
        showUserName: true,
        showUserRole: true,
        showCustomerName: true,
      );

      final sentPayloads = <Uint8List>[];
      PrinterService.instance.sendReceiptOverride = (printer, data) async {
        sentPayloads.add(await buildReceiptBuffer(data));
      };

      await PrinterService.instance.printOrderReceipt(
        const ReceiptData(
          order: ReceiptOrder(
            orderNumber: 'ORD-DINE-1',
            orderType: 'DineIn',
            tableName: 'Table 2',
            pax: 2,
            subtotal: 150,
            total: 150,
            customerName: 'Dine Guest',
            customerPhone: '9000011111',
          ),
          items: [
            ReceiptItem(cartItemId: 1, name: 'Dosa', quantity: 1, lineTotal: 150),
          ],
        ),
      );

      await PrinterService.instance.printOrderReceipt(
        const ReceiptData(
          order: ReceiptOrder(
            orderNumber: 'ORD-QS-1',
            orderType: 'QuickSale',
            subtotal: 80,
            total: 80,
            customerName: 'Quick Guest',
            customerPhone: '9000022222',
          ),
          items: [
            ReceiptItem(cartItemId: 2, name: 'Coffee', quantity: 1, lineTotal: 80),
          ],
        ),
      );

      expect(sentPayloads, hasLength(2));
      final dineText = utf8.decode(sentPayloads[0], allowMalformed: true);
      expect(dineText, contains('Santhosh (Admin)'));
      expect(dineText, contains('Customer: Dine Guest'));
      expect(dineText, contains('Phone: 9000011111'));
      expect(dineText, contains('Table 2'));

      final qsText = utf8.decode(sentPayloads[1], allowMalformed: true);
      expect(qsText, contains('Santhosh (Admin)'));
      expect(qsText, contains('Customer: Quick Guest'));
      expect(qsText, contains('Phone: 9000022222'));
      expect(qsText, contains('Quick Sale'));
    });

    testWidgets('ReceiptPreviewDialog renders User Name (Role) and Customer details in sync with printed receipt',
        (tester) async {
      await SettingsService.instance.setOrderReceiptDisplaySettings(
        showUserName: true,
        showUserRole: true,
        showCustomerName: true,
      );
      await TerminalService.instance.selectTerminal(
        const TerminalModel(
          id: 1,
          businessId: '001',
          terminalName: 'Counter',
          terminalCode: 'POS-1',
          terminalType: 'Primary',
          status: 'Active',
        ),
      );

      ReceiptData? printedData;
      PrinterService.instance.sendReceiptOverride = (_, data) async {
        printedData = data;
      };

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReceiptPreviewDialog(
              businessName: 'Spice Garden',
              order: const ReceiptOrder(
                orderNumber: 'ORD-PREVIEW-1',
                orderType: 'QuickSale',
                subtotal: 120,
                total: 120,
                customerName: 'Anita Rao',
                customerPhone: '9988776655',
              ),
              items: const [
                ReceiptItem(cartItemId: 1, name: 'Latte', quantity: 1, lineTotal: 120),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Santhosh (Admin)'), findsOneWidget);
      expect(find.text('Customer: Anita Rao'), findsOneWidget);
      expect(find.text('Phone: 9988776655'), findsOneWidget);
      expect(printedData, isNotNull);
      expect(printedData!.showUserNameOnReceipt, isTrue);
      expect(printedData!.showUserRoleOnReceipt, isTrue);
      expect(printedData!.showCustomerDetailsOnReceipt, isTrue);
    });
  });

  group('Product Report — Product with Modifier receipt setting', () {
    final categoriesWithModifiers = [
      {
        'category_name': 'Burgers',
        'total_qty': 3,
        'total_refund_qty': 0,
        'total_net_qty': 3,
        'total_amount': 800.0,
        'products': [
          {
            'product_id': 10,
            'product_name': 'Classic Burger',
            'qty_sold': 3,
            'refund_qty': 0,
            'net_qty': 3,
            'net_amount': 800.0,
            'base_net_amount': 650.0,
            'modifiers': [
              {
                'modifier_name': 'Extra Cheese',
                'qty_sold': 5,
                'net_qty': 5,
                'net_amount': 100.0,
              },
              {
                'modifier_name': 'Extra Patty',
                'qty_sold': 2,
                'net_qty': 2,
                'net_amount': 50.0,
              },
            ],
          },
        ],
      },
    ];
    final summary = {
      'total_categories': 1,
      'total_products': 1,
      'total_qty_sold': 3,
      'total_refund_qty': 0,
      'total_net_qty': 3,
      'total_product_sales': 800.0,
    };

    test('buildProductReportLines keeps combined entry when disabled and prints separate modifiers when enabled without altering Category Report',
        () {
      final disabledText = buildProductReportLines(
        businessName: 'Test Diner',
        targetDate: '01-12-2026',
        categories: categoriesWithModifiers,
        summary: summary,
        showProductWithModifier: false,
      ).map((l) => l.text).join('\n');

      expect(disabledText, contains('Classic Burger'));
      expect(disabledText, contains('Rs 800.00'));
      expect(disabledText, isNot(contains('Extra Cheese')));
      expect(disabledText, isNot(contains('Rs 650.00')));
      expect(disabledText, contains('Total Product Sales:'));

      final enabledText = buildProductReportLines(
        businessName: 'Test Diner',
        targetDate: '01-12-2026',
        categories: categoriesWithModifiers,
        summary: summary,
        showProductWithModifier: true,
      ).map((l) => l.text).join('\n');

      expect(enabledText, contains('Classic Burger'));
      expect(enabledText, contains('Rs 650.00'));
      expect(enabledText, contains('> Extra Cheese'));
      expect(enabledText, contains('5'));
      expect(enabledText, contains('Rs 100.00'));
      expect(enabledText, contains('> Extra Patty'));
      expect(enabledText, contains('2'));
      expect(enabledText, contains('Rs 50.00'));
      // Overall category & report totals remain intact (Rs 800.00)
      expect(enabledText, contains('Sub Total'));
      expect(enabledText, contains('Total Product Sales:'));
      expect(enabledText, contains('Rs 800.00'));

      // Category Report groups by category and displays modifiers + base + combined amount
      final categoryText = buildCategoryReportLines(
        businessName: 'Test Diner',
        targetDate: '01-12-2026',
        categories: categoriesWithModifiers,
        summary: summary,
      ).map((l) => l.text).join('\n');

      expect(categoryText, contains('Burgers - 3'));
      expect(categoryText, contains('Classic Burger'));
      expect(categoryText, contains('Rs 800.00'));
      expect(categoryText, contains('Base'));
      expect(categoryText, contains('Rs 650.00'));
      expect(categoryText, contains('> Extra Cheese'));
      expect(categoryText, contains('Rs 100.00'));
      expect(categoryText, contains('> Extra Patty'));
      expect(categoryText, contains('Rs 50.00'));
      expect(categoryText, contains('Sub Total (Burgers)'));
    });

    test('ReceiptService.printProductReportResult applies saved showProductWithModifier setting',
        () async {
      await TerminalService.instance.selectTerminal(
        const TerminalModel(
          id: 1,
          businessId: '001',
          terminalName: 'Counter',
          terminalCode: 'POS-1',
          terminalType: 'Primary',
          status: 'Active',
        ),
      );
      await SettingsService.instance.setOrderReceiptDisplaySettings(
        showUserName: false,
        showUserRole: false,
        showCustomerName: false,
        showProductWithModifier: true,
      );
      await PrinterService.instance.update(
        id: 1,
        printerName: 'Counter LAN',
        connectionType: 'lan',
        ipAddress: '192.168.1.50',
        port: 9100,
        printReports: true,
      );

      final printedBuffers = <List<int>>[];
      PrinterService.reportPrintDispatcherOverride = (_, bytes) async {
        printedBuffers.add(bytes);
      };
      addTearDown(() => PrinterService.reportPrintDispatcherOverride = null);

      final res = await ReceiptService.printProductReportResult(
        targetDate: '01-12-2026',
        categories: categoriesWithModifiers,
        summary: summary,
      );
      expect(res.success, isTrue);
      expect(printedBuffers, hasLength(1));

      final rawText = utf8.decode(printedBuffers.first, allowMalformed: true);
      expect(rawText, contains('Classic Burger'));
      expect(rawText, contains('Rs 650.00'));
      expect(rawText, contains('> Extra Cheese'));
      expect(rawText, contains('Rs 100.00'));
      expect(rawText, contains('Rs 800.00'));
    });
  });
}
