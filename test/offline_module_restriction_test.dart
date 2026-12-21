import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/location_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/analytics_dashboard_screen.dart';
import 'package:flutter_frontend/screens/cash_shifts_screen.dart';
import 'package:flutter_frontend/screens/dashboard_screen.dart';
import 'package:flutter_frontend/screens/delivery_screen.dart';
import 'package:flutter_frontend/screens/kitchen_in_screen.dart';
import 'package:flutter_frontend/screens/kitchen_in_t_screen.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/screens/offline_sales_history_screen.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/screens/reports_screen.dart';
import 'package:flutter_frontend/screens/sales_commission_screen.dart';
import 'package:flutter_frontend/screens/sales_history_screen.dart';
import 'package:flutter_frontend/screens/smart_ordering_screen.dart';
import 'package:flutter_frontend/screens/view_orders_screen.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/barcode_scanner_service.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/offline_module_restricted_card.dart';

const _loc = LocationModel(
  id: 10,
  businessId: '500',
  name: 'Main Branch',
  locationCode: 'MB-01',
  status: 'Active',
  isDefault: true,
);

const _user = UserModel(
  id: 1,
  businessId: '500',
  companyName: 'Restriction Test Cafe',
  username: 'admin',
  email: 'admin@test.pos',
  role: 'Admin',
  status: 'Active',
  expirationDate: '2099-12-31',
  allowedLocations: [_loc],
);

const _terminal = TerminalModel(
  id: 1,
  businessId: '500',
  locationId: 10,
  terminalName: 'POS-1',
  terminalCode: 'P-01',
  terminalType: 'Primary',
  status: 'Active',
);

Future<void> _settle(WidgetTester tester, {int ticks = 8}) async {
  await tester.pump();
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SocketService.instance.skipConnectionForTest = true;
    OrderSqlite.instance.skipDbOpenForTest = true;
    SettingsService.setMockSqliteDb(null);
    ProductRepository.instance.cache = InMemoryProductCache();
    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    await OrderSqlite.instance.clear();
    await ProductCatalog.instance.resetForTests();
    await FloorPlanState.instance.resetForTests();
    BusinessModuleService.instance.setMockConfig(
      const BusinessModuleConfig(
        businessId: '500',
        locationId: 10,
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleSmartOrdering: true,
        moduleAnalyticsDashboard: true,
        moduleSalesCommission: true,
        modulePrinters: true,
      ),
    );
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'tok-500',
      AppConstants.prefUser: _user.toJsonString(),
      AppConstants.prefTerminal: _terminal.toJsonString(),
      AppConstants.prefLocationId: 10,
      SettingsService.prefViewOrdersModeKey:
          SettingsService.kViewOrdersModeIndividual,
    });
    await TerminalService.instance.loadStoredTerminal();
    await SettingsService.instance.getViewOrdersMode();
    await AppModeController.instance.init();
    await AppModeController.instance.setOfflineMode();
  });

  tearDown(() async {
    await BarcodeScannerService.instance.stop();
    await SocketService.instance.disconnect();
    await AppModeController.instance.setOnlineMode();
    BusinessModuleService.instance.resetToDefault();
  });

  test('kOfflineRestrictedSections contains exactly the 10 required modules', () {
    expect(kOfflineRestrictedSections, {
      PosSection.dashboard,
      PosSection.kitchenIn,
      PosSection.kitchenInT,
      PosSection.smartOrdering,
      PosSection.delivery,
      PosSection.cashShifts,
      PosSection.salesHistory,
      PosSection.reports,
      PosSection.analysis,
      PosSection.salesCommission,
    });
  });

  testWidgets('All 10 restricted modules display OfflineModuleRestrictedCard in Offline Mode while Quick Sale and Offline Sales History stay accessible', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(const MaterialApp(home: MainScreen()));
    await _settle(tester);

    // Quick Sale stays accessible offline.
    expect(find.byType(QuickSaleScreen), findsOneWidget);
    expect(find.byKey(const Key('offline_module_restricted_view')), findsNothing);

    // Check sidebar modules directly.
    final sidebarCases = <(String, String, Type)>[
      ('Dashboard', 'Dashboard', DashboardScreen),
      ('Kitchen In', 'Kitchen In', KitchenInScreen),
      ('Kitchen In (T)', 'Kitchen In (T)', KitchenInTScreen),
      ('Smart Ordering', 'Smart Ordering', SmartOrderingScreen),
      ('Delivery', 'Delivery', DeliveryScreen),
    ];

    for (final (navLabel, expectedBadge, screenType) in sidebarCases) {
      await tester.tap(find.text(navLabel).first);
      await _settle(tester);
      expect(
        find.byKey(const Key('offline_module_restricted_view')),
        findsOneWidget,
        reason: '$navLabel should be restricted offline',
      );
      expect(
        find.text(OfflineModuleRestrictedCard.offlineMessage),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('offline_module_restricted_view')),
          matching: find.text(expectedBadge),
        ),
        findsOneWidget,
      );
      expect(find.byType(screenType), findsNothing);
    }

    // Check Settings dropdown modules.
    final settingsDropdownCases = <(String, String, Type)>[
      ('Cash Register Shifts', 'Cash Register Shifts & Reports', CashShiftsScreen),
      ('Sales History', 'Sales History', SalesHistoryScreen),
      ('Reports', 'Reports', ReportsScreen),
      ('Analysis', 'Analysis', AnalyticsDashboardScreen),
      ('Sales Commission', 'Sales Commission', SalesCommissionScreen),
    ];

    for (final (menuLabel, expectedBadge, screenType) in settingsDropdownCases) {
      await tester.tap(find.byIcon(Icons.settings_outlined).first);
      await _settle(tester);
      await tester.tap(find.text(menuLabel).last);
      await _settle(tester);
      expect(
        find.byKey(const Key('offline_module_restricted_view')),
        findsOneWidget,
        reason: '$menuLabel should be restricted offline',
      );
      expect(
        find.text(OfflineModuleRestrictedCard.offlineMessage),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const Key('offline_module_restricted_view')),
          matching: find.text(expectedBadge),
        ),
        findsOneWidget,
      );
      expect(find.byType(screenType), findsNothing);
    }

    // Offline Sales History stays accessible offline.
    await tester.tap(find.byIcon(Icons.settings_outlined).first);
    await _settle(tester);
    await tester.tap(find.text('Offline Sales History').last);
    await _settle(tester);
    expect(find.byType(OfflineSalesHistoryScreen), findsOneWidget);
    expect(find.byKey(const Key('offline_module_restricted_view')), findsNothing);

    // Go back to Dashboard -> tap "Open Quick Sale" on the restriction card.
    await tester.tap(find.text('Dashboard').first);
    await _settle(tester);
    await tester.tap(find.byKey(const Key('offline_restricted_quick_sale_btn')));
    await _settle(tester);
    expect(find.byType(QuickSaleScreen), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('ViewOrdersScreen (Common View) restricts Kitchen In, Kitchen In (T), and Smart Ordering offline', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1024, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: ViewOrdersScreen()),
    );
    await _settle(tester);

    expect(find.byKey(const Key('offline_module_restricted_view')), findsOneWidget);
    expect(find.text(OfflineModuleRestrictedCard.offlineMessage), findsOneWidget);
    expect(find.byType(KitchenInScreen), findsNothing);
    expect(find.byType(KitchenInTScreen), findsNothing);
    expect(find.byType(SmartOrderingScreen), findsNothing);

    await tester.tap(find.text('Kitchen In (T)'));
    await _settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const Key('offline_module_restricted_view')),
        matching: find.text('Kitchen In (T)'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.text('Smart Ordering'));
    await _settle(tester);
    expect(
      find.descendant(
        of: find.byKey(const Key('offline_module_restricted_view')),
        matching: find.text('Smart Ordering'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('OfflineModuleRestrictedCard renders cleanly on compact 380x700 Android viewport', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(380, 700);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: OfflineModuleRestrictedCard(
            moduleName: 'Cash Register Shifts & Reports',
            moduleIcon: PosSection.cashShifts.icon,
            onOpenQuickSale: () {},
          ),
        ),
      ),
    );
    await _settle(tester);
    expect(find.text(OfflineModuleRestrictedCard.offlineMessage), findsOneWidget);
    expect(find.text('Cash Register Shifts & Reports'), findsOneWidget);
    expect(find.byKey(const Key('offline_restricted_switch_online_btn')), findsOneWidget);
    expect(find.byKey(const Key('offline_restricted_quick_sale_btn')), findsOneWidget);
  });
}
