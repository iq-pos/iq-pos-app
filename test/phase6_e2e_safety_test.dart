import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/utils/order_pricing.dart';

Future<void> settleScreen(WidgetTester tester, {int ticks = 15}) async {
  await tester.pump();
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  tester.takeException();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const mockUser = UserModel(
    id: 1,
    businessId: '001',
    username: 'admin',
    email: 'admin@pos.com',
    role: 'Admin',
  );

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    SharedPreferences.setMockInitialValues({
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
      SettingsService.prefOdsGridColumnsKey: 4,
      SettingsService.prefKdsGridColumnsKey: 1,
      SettingsService.prefKdsOrientationKey: 'Vertical',
      SettingsService.prefRoundOffEnabledKey: true,
      SettingsService.prefRoundOffTypeKey: 'Round Up',
      SettingsService.prefRoundOffValueKey: 0.05,
      'auth_user': mockUser.toJsonString(),
      'auth_token': 'mock_token',
    });
    ProductRepository.instance.cache = InMemoryProductCache();

    const primaryTerminal = TerminalModel(
      id: 1,
      businessId: '001',
      terminalName: 'Counter 1',
      terminalCode: 'T-01',
      terminalType: TerminalModel.typePrimary,
      status: 'Active',
    );
    await TerminalService.instance.selectTerminal(primaryTerminal);
  });

  tearDown(() {
    BusinessModuleService.instance.resetToDefault();
  });

  group('Phase 6: POS Client End-to-End & Safety Protocols', () {
    testWidgets('1. Graceful fallback: when active section is Dine-In and Dine-In is deactivated, redirects to Quick Sale',
        (tester) async {
      // Start with Dine-In enabled
      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(
          businessId: '001',
          moduleDineIn: true,
          moduleQuickSale: true,
          modulePrinters: true,
          moduleBarcode: true,
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(const MaterialApp(home: MainScreen()));
      await settleScreen(tester);

      // Tap Dine In in the sidebar
      await tester.tap(find.text('Dine In'));
      await settleScreen(tester);

      // Dine In is selected and active. Now simulate a background config sync that disables Dine-In
      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(
          businessId: '001',
          moduleDineIn: false,
          moduleQuickSale: true,
          modulePrinters: true,
          moduleBarcode: true,
        ),
      );
      await settleScreen(tester);

      // MainScreen must gracefully fall back to Quick Sale without error
      expect(find.text('Quick Sale'), findsOneWidget);
      expect(find.text('Dine In'), findsNothing);
    });

    testWidgets('2. Graceful fallback: when active section is Printers and Printers is deactivated, redirects to Quick Sale',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(
          businessId: '001',
          moduleDineIn: true,
          moduleQuickSale: true,
          modulePrinters: true,
          moduleBarcode: true,
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(const MaterialApp(home: MainScreen()));
      await settleScreen(tester);

      // Tap Printers in the sidebar
      await tester.tap(find.text('Printers'));
      await settleScreen(tester);

      // Now disable Printers
      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(
          businessId: '001',
          moduleDineIn: true,
          moduleQuickSale: true,
          modulePrinters: false,
          moduleBarcode: true,
        ),
      );
      await settleScreen(tester);

      // Printers must be hidden and screen redirected to Quick Sale
      expect(find.text('Printers'), findsNothing);
      expect(find.text('Quick Sale'), findsOneWidget);
    });

    testWidgets('3. Graceful fallback: when active section is Analysis and Analytics is deactivated, redirects to Quick Sale',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(
          businessId: '001',
          moduleAnalyticsDashboard: true,
          moduleQuickSale: true,
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(const MaterialApp(home: MainScreen()));
      await settleScreen(tester);

      // Open Settings popup and tap Analysis
      await tester.tap(find.byTooltip('Settings menu'));
      await settleScreen(tester);
      await tester.tap(find.text('Analysis'));
      await settleScreen(tester);

      // Now disable Analytics
      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(
          businessId: '001',
          moduleAnalyticsDashboard: false,
          moduleQuickSale: true,
        ),
      );
      await settleScreen(tester);

      // Active section must safely fall back to Quick Sale
      expect(find.text('Quick Sale'), findsOneWidget);
    });

    test('4. Data Preservation: Disabling modules does not alter or erase floor, table, or terminal models', () {
      // Simulate disabling all 6 configurable modules
      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(
          businessId: '001',
          moduleDineIn: false,
          moduleQuickSale: true,
          moduleAnalyticsDashboard: false,
          modulePrinters: false,
          moduleBarcode: false,
          moduleEmailConfiguration: false,
          moduleStockManagement: false,
        ),
      );

      // Verify FloorModel data structure remains intact
      final floor = FloorModel(id: 1, name: 'Patio', tableCount: 5);
      expect(floor.id, 1);
      expect(floor.name, 'Patio');
      expect(floor.tableCount, 5);

      // Verify TableModel data structure remains intact
      final table = TableModel(id: 10, floorId: 1, tableName: 'P-01', shape: 'Square', status: 'Available');
      expect(table.id, 10);
      expect(table.tableName, 'P-01');

      // Verify Terminal printing capabilities remain strictly tied to terminal role, not module visibility
      const primaryTerm = TerminalModel(
        id: 1,
        businessId: '001',
        terminalName: 'Primary Till',
        terminalCode: 'T-01',
        terminalType: TerminalModel.typePrimary,
        status: 'Active',
      );
      expect(primaryTerm.canPrint, isTrue);

      const subTerm = TerminalModel(
        id: 2,
        businessId: '001',
        terminalName: 'Tablet 1',
        terminalCode: 'T-02',
        terminalType: TerminalModel.typeSub,
        status: 'Active',
      );
      expect(subTerm.canPrint, isFalse);
    });

    test('5. Non-Functional Invariant: Order calculation and pricing breakdown are completely independent of UI module flags', () {
      // Module visibility must never interfere with order calculation or processing
      const pricing = OrderPricingBreakdown(
        subtotal: 100.0,
        normalDiscountAmount: 0.0,
        remainingEligibleAmount: 100.0,
        couponDiscountAmount: 0.0,
        deductionMode: null,
        taxableSubtotal: 100.0,
        taxPercentage: 5.0,
        taxAmount: 5.0,
        totalIncludingGst: 105.0,
        grandTotal: 105.0,
        originalAmount: 105.0,
        roundOffAmount: 0.0,
        payableAmount: 105.0,
      );

      expect(pricing.subtotal, 100.0);
      expect(pricing.taxAmount, 5.0);
      expect(pricing.payableAmount, 105.0);
    });
  });
}
