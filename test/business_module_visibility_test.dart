import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/kitchen_in_t_screen.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/widgets/app_header.dart';

Future<void> settleScreen(WidgetTester tester, {int ticks = 15}) async {
  await tester.pump();
  for (var i = 0; i < ticks; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  tester.takeException();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    const mockUser = UserModel(
      id: 1,
      businessId: '001',
      username: 'admin',
      email: 'admin@pos.com',
      role: 'Admin',
    );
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

  group('Sidebar UI Visibility Rules', () {
    testWidgets('When Dine-In disabled: Hides Dine In and Kitchen In, keeps Kitchen In (T) & Quick Sale',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleDineIn: false,
          moduleQuickSale: true,
          modulePrinters: true,
          moduleBarcode: true,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(home: MainScreen()),
      );
      await settleScreen(tester);

      // Quick Sale must be present
      expect(find.text('Quick Sale'), findsOneWidget);
      // Kitchen In (T) must be kept visible in sidebar
      expect(find.text('Kitchen In (T)'), findsOneWidget);
      // Dine In and Kitchen In must be hidden
      expect(find.text('Dine In'), findsNothing);
      expect(find.text('Kitchen In'), findsNothing);
    });

    testWidgets('When Dine-In enabled: Shows Dine In and Kitchen In in sidebar',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleDineIn: true,
          moduleQuickSale: true,
          modulePrinters: true,
          moduleBarcode: true,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(home: MainScreen()),
      );
      await settleScreen(tester);

      expect(find.text('Quick Sale'), findsOneWidget);
      expect(find.text('Dine In'), findsOneWidget);
      expect(find.text('Kitchen In'), findsOneWidget);
      expect(find.text('Kitchen In (T)'), findsOneWidget);
    });

    testWidgets('When Printers disabled: Hides Printers from sidebar',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          modulePrinters: false,
          moduleBarcode: true,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(home: MainScreen()),
      );
      await settleScreen(tester);

      expect(find.text('Printers'), findsNothing);
      expect(find.text('Barcode Scanner'), findsOneWidget);
    });

    testWidgets('When Barcode disabled: Hides Barcode Scanner from sidebar',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          modulePrinters: true,
          moduleBarcode: false,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(home: MainScreen()),
      );
      await settleScreen(tester);

      expect(find.text('Barcode Scanner'), findsNothing);
      expect(find.text('Printers'), findsOneWidget);
    });

    testWidgets('When Smart Ordering disabled: Hides Smart Ordering option below Kitchen In (T) in sidebar',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleSmartOrdering: false,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(home: MainScreen()),
      );
      await settleScreen(tester);

      expect(find.text('Kitchen In (T)'), findsOneWidget);
      expect(find.text('Smart Ordering'), findsNothing);
    });

    testWidgets('When Smart Ordering enabled: Shows Smart Ordering option below Kitchen In (T) in sidebar',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleSmartOrdering: true,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(home: MainScreen()),
      );
      await settleScreen(tester);

      expect(find.text('Kitchen In (T)'), findsOneWidget);
      expect(find.text('Smart Ordering'), findsOneWidget);
    });
  });

  group('Kitchen In (T) Screen Button Visibility Rules', () {
    testWidgets('When Dine-In disabled: Hides ODS Mode & Kitchen Mode buttons, keeps Refresh button',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleDineIn: false,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: KitchenInTScreen(),
          ),
        ),
      );
      await settleScreen(tester);

      expect(find.text('ODS Mode'), findsNothing);
      expect(find.text('Kitchen Mode'), findsNothing);
      expect(find.text('Refresh'), findsWidgets);
    });

    testWidgets('When Dine-In enabled: Shows ODS Mode and Kitchen Mode buttons',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleDineIn: true,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: KitchenInTScreen(),
          ),
        ),
      );
      await settleScreen(tester);

      expect(find.text('ODS Mode'), findsOneWidget);
      expect(find.text('Kitchen Mode'), findsOneWidget);
      expect(find.text('Refresh'), findsWidgets);
    });
  });

  group('Header Settings Menu Visibility Rules', () {
    testWidgets('When Analytics disabled: Hides Analysis from header settings popup',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleAnalyticsDashboard: false,
          moduleStockManagement: true,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: PreferredSize(
              preferredSize: const Size.fromHeight(68),
              child: AppHeader(
                activeSection: PosSection.quickSale,
                onSectionSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await settleScreen(tester);

      // Open Settings popup menu
      await tester.tap(find.byTooltip('Settings menu'));
      await settleScreen(tester);

      expect(find.text('Analysis'), findsNothing);
      expect(find.text('Stock Management'), findsOneWidget);
    });

    testWidgets('When Stock Management disabled: Hides Stock Management from header settings popup',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleAnalyticsDashboard: true,
          moduleStockManagement: false,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: PreferredSize(
              preferredSize: const Size.fromHeight(68),
              child: AppHeader(
                activeSection: PosSection.quickSale,
                onSectionSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await settleScreen(tester);

      // Open Settings popup menu
      await tester.tap(find.byTooltip('Settings menu'));
      await settleScreen(tester);

      expect(find.text('Analysis'), findsOneWidget);
      expect(find.text('Stock Management'), findsNothing);
    });

    testWidgets('When Sales Commission disabled: Hides Sales Commission from header settings popup while keeping others',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleAnalyticsDashboard: true,
          moduleStockManagement: true,
          moduleSalesCommission: false,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: PreferredSize(
              preferredSize: const Size.fromHeight(68),
              child: AppHeader(
                activeSection: PosSection.quickSale,
                onSectionSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await settleScreen(tester);

      await tester.tap(find.byTooltip('Settings menu'));
      await settleScreen(tester);

      expect(find.text('Sales Commission'), findsNothing);
      expect(find.text('Analysis'), findsOneWidget);
      expect(find.text('Stock Management'), findsOneWidget);
    });

    testWidgets('When Sales Commission enabled: Shows Sales Commission in header settings popup',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleSalesCommission: true,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: PreferredSize(
              preferredSize: const Size.fromHeight(68),
              child: AppHeader(
                activeSection: PosSection.quickSale,
                onSectionSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      await settleScreen(tester);

      await tester.tap(find.byTooltip('Settings menu'));
      await settleScreen(tester);

      expect(find.text('Sales Commission'), findsOneWidget);
    });
  });

  group('Settings Screen Visibility Rules', () {
    testWidgets('When Floor & Table Management disabled: Hides Floor & Table nav option and card',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleDineIn: false,
          moduleEmailConfiguration: true,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SettingsScreen())),
      );
      await settleScreen(tester);

      expect(find.text('Floor & Table Management'), findsNothing);
      expect(find.text('Email Configuration'), findsWidgets);
    });

    testWidgets('When Email Configuration disabled: Hides Email Configuration nav option and card',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleDineIn: true,
          moduleEmailConfiguration: false,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SettingsScreen())),
      );
      await settleScreen(tester);

      expect(find.text('Email Configuration'), findsNothing);
      expect(find.text('Floor & Table Management'), findsWidgets);
    });

    testWidgets('When Smart Ordering disabled: Hides Smart Ordering & Customer Settings option from Settings',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleSmartOrdering: false,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SettingsScreen())),
      );
      await settleScreen(tester);

      expect(find.text('Smart Ordering & Customer Settings'), findsNothing);
    });

    testWidgets('When Smart Ordering enabled: Shows Smart Ordering & Customer Settings option in Settings',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleSmartOrdering: true,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SettingsScreen())),
      );
      await settleScreen(tester);

      expect(find.text('Smart Ordering & Customer Settings'), findsWidgets);
    });

    testWidgets('When Dine-In disabled: Product Grid Layout hides ODS and KDS related text and options',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleDineIn: false,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(initialCategory: SettingsCategory.gridLayout),
          ),
        ),
      );
      await settleScreen(tester);

      // Product Grid card title is Product Grid Layout Settings (without ODS & KDS)
      expect(find.text('Product Grid Layout Settings'), findsWidgets);
      expect(find.text('Product Images Visibility'), findsOneWidget);

      // ODS and KDS options must be hidden
      expect(find.text('ODS Card Grid (Order Display System)'), findsNothing);
      expect(find.text('KDS Card Grid (Kitchen Display System)'), findsNothing);
      expect(find.text('KDS Orientation'), findsNothing);
    });

    testWidgets('When Dine-In enabled: Product Grid Layout shows ODS and KDS options',
        (tester) async {
      BusinessModuleService.instance.setMockConfig(
        BusinessModuleConfig(
          businessId: '001',
          moduleDineIn: true,
          updatedAt: DateTime.now(),
        ),
      );

      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(initialCategory: SettingsCategory.gridLayout),
          ),
        ),
      );
      await settleScreen(tester);

      expect(find.text('Product, ODS & KDS Grid Layout Settings'), findsWidgets);
      expect(find.text('ODS Card Grid (Order Display System)'), findsOneWidget);
      expect(find.text('KDS Card Grid (Kitchen Display System)'), findsOneWidget);
      expect(find.text('KDS Orientation'), findsOneWidget);
    });
  });
}
