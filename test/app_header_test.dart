import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/app_header.dart';
import 'package:flutter_frontend/widgets/cash_float/drawer_status_pill.dart';
import 'package:flutter_frontend/widgets/refresh_products_button.dart';
import 'package:flutter_frontend/widgets/sidebar_widget.dart';

const _user = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Chili Restaurant',
  username: 'Sarah Jenkins',
  email: 'sarah@chili.test',
  phone: '9876543210',
  industry: 'Restaurant',
  role: 'Admin',
);

Future<void> _pumpHeader(
  WidgetTester tester, {
  PosSection active = PosSection.quickSale,
  ValueChanged<PosSection>? onSelected,
  Size size = const Size(1400, 800),
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    MaterialApp(
      routes: {
        '/login': (_) => const Scaffold(body: Text('LOGIN SCREEN')),
      },
      home: Scaffold(
        body: Column(
          children: [
            AppHeader(
              activeSection: active,
              onSectionSelected: onSelected ?? (_) {},
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _user.toJsonString(),
    });
    // Logging out erases the stored product catalogue. These tests are about
    // the header, so the store is swapped for the in-memory one rather than
    // letting a sign-out reach a real database file.
    ProductRepository.instance.cache = InMemoryProductCache();
    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: '100',
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleAnalyticsDashboard: true,
        modulePrinters: true,
        moduleBarcode: true,
        moduleEmailConfiguration: true,
        moduleStockManagement: true,
      ),
    );
  });

  tearDown(() {
    BusinessModuleService.instance.resetToDefault();
  });

  group('AppHeader', () {
    testWidgets('shows IQ POS branding on the left', (tester) async {
      await _pumpHeader(tester);

      expect(find.text('IQ POS'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      // The old branding is gone from the shell entirely.
      expect(find.text('CHILI POS'), findsNothing);
    });

    testWidgets('renders the clock, Settings, Logout and profile', (tester) async {
      await _pumpHeader(tester);

      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Logout'), findsOneWidget);
      expect(find.byIcon(Icons.account_circle_outlined), findsOneWidget);

      // Clock: "TUE 11:34:32 AM" over "21/07/2026".
      expect(find.textContaining(RegExp(r'^[A-Z]{3} \d{2}:\d{2}:\d{2} (AM|PM)$')), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\d{2}/\d{2}/\d{4}$')), findsOneWidget);
    });

    testWidgets('positions header items in order: Date & Time -> Refresh -> Settings -> Logout -> Notification -> Profile',
        (tester) async {
      await _pumpHeader(tester);

      expect(find.byType(RefreshProductsButton), findsOneWidget);
      expect(find.text('Refresh'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Logout'), findsOneWidget);
      expect(find.byIcon(Icons.notifications_none_rounded), findsOneWidget);
      expect(find.byIcon(Icons.account_circle_outlined), findsOneWidget);

      final clock = tester.getRect(
        find.textContaining(RegExp(r'^[A-Z]{3} \d{2}:\d{2}:\d{2} (AM|PM)$')),
      );
      final refresh = tester.getRect(find.byType(RefreshProductsButton));
      final settings = tester.getRect(find.text('Settings'));
      final logout = tester.getRect(find.text('Logout'));
      final sync = tester.getRect(find.byKey(const Key('header_sync_button')));
      final notification = tester.getRect(find.byIcon(Icons.notifications_none_rounded));
      final profile = tester.getRect(find.byIcon(Icons.account_circle_outlined));

      // Order: Date & Time -> Refresh -> Settings -> Logout -> Sync Icon -> Notification Icon -> Profile Icon
      expect(clock.right, lessThanOrEqualTo(refresh.left));
      expect(refresh.right, lessThanOrEqualTo(settings.left));
      expect(settings.right, lessThanOrEqualTo(logout.left));
      expect(logout.right, lessThanOrEqualTo(sync.left));
      expect(sync.right, lessThanOrEqualTo(notification.left));
      expect(notification.right, lessThanOrEqualTo(profile.left));
    });

    testWidgets('Refresh is enabled and idle when no sync is running',
        (tester) async {
      await _pumpHeader(tester);

      expect(ProductCatalog.instance.isRefreshing, isFalse);
      expect(find.text('Refreshing…'), findsNothing);
      expect(
        tester.widget<InkWell>(
          find.descendant(
            of: find.byType(RefreshProductsButton),
            matching: find.byType(InkWell),
          ),
        ).onTap,
        isNotNull,
      );
    });

    testWidgets('Settings dropdown lists exactly the header-only sections',
        (tester) async {
      await _pumpHeader(tester);

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      expect(find.text('Sales History'), findsOneWidget);
      expect(find.text('Inventory'), findsOneWidget);
      expect(find.text('Category'), findsOneWidget);
      expect(find.text('Analysis'), findsOneWidget);
      expect(find.text('Settings and POS Configuration'), findsOneWidget);
    });

    testWidgets('selecting a dropdown entry reports the section', (tester) async {
      PosSection? selected;
      await _pumpHeader(tester, onSelected: (s) => selected = s);

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Inventory'));
      await tester.pumpAndSettle();

      expect(selected, PosSection.inventory);
    });

    testWidgets('the active section is check-marked in the dropdown', (tester) async {
      await _pumpHeader(tester, active: PosSection.analysis);

      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    });

    testWidgets('drops the clock and labels on narrow screens without overflow',
        (tester) async {
      await _pumpHeader(tester, size: const Size(400, 800));

      expect(tester.takeException(), isNull);
      // Labels and clock give way; the actions stay reachable as icons.
      expect(find.text('Settings'), findsNothing);
      expect(find.text('Logout'), findsNothing);
      expect(find.text('Refresh'), findsNothing);
      expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
      expect(find.byIcon(Icons.sync_rounded), findsOneWidget);
      expect(find.byIcon(Icons.settings_outlined), findsOneWidget);
      expect(find.byIcon(Icons.logout_rounded), findsOneWidget);
      expect(find.byIcon(Icons.account_circle_outlined), findsOneWidget);
    });

    testWidgets('header no longer carries terminal badge, live badge, or cash drawer option',
        (tester) async {
      await _pumpHeader(tester);

      expect(find.text('Live'), findsNothing);
      expect(find.text('Offline'), findsNothing);
      expect(find.text('PRIMARY'), findsNothing);
      expect(find.text('SUB'), findsNothing);
      expect(find.byType(DrawerStatusPill), findsNothing);
      expect(find.text('Cash Drawer'), findsNothing);
      expect(find.textContaining('Drawer:'), findsNothing);
    });

    testWidgets('profile dropdown shows the signed-in user and terminal name',
        (tester) async {
      await TerminalService.instance.selectTerminal(
        const TerminalModel(
          id: 1,
          businessId: '100',
          terminalName: 'Front Counter',
          terminalCode: 'POS-01',
          terminalType: 'Primary',
          status: 'Active',
        ),
      );

      await _pumpHeader(tester);

      await tester.tap(find.byIcon(Icons.account_circle_outlined));
      await tester.pumpAndSettle();

      expect(find.text('Sarah Jenkins'), findsOneWidget);
      expect(find.text('Admin'), findsOneWidget);
      expect(find.text('Chili Restaurant'), findsOneWidget);
      expect(find.text('sarah@chili.test'), findsOneWidget);
      expect(find.text('Terminal: Front Counter'), findsOneWidget);
    });

    testWidgets('uses iq_logo_transparent_corners left branding icon without green border',
        (tester) async {
      await _pumpHeader(tester);

      final imageFinder = find.descendant(
        of: find.byType(AppHeader),
        matching: find.byType(Image),
      );
      expect(imageFinder, findsOneWidget);
      final image = tester.widget<Image>(imageFinder);
      expect(image.image, isA<AssetImage>());
      expect(
        (image.image as AssetImage).assetName,
        'assets/images/iq_logo_transparent_corners.png',
      );

      final logoContainer = tester.widget<Container>(
        find
            .ancestor(of: imageFinder, matching: find.byType(Container))
            .first,
      );
      final decoration = logoContainer.decoration as BoxDecoration?;
      expect(decoration?.border, isNull);
    });
  });

  group('Logout', () {
    testWidgets('asks for confirmation and cancel keeps the session', (tester) async {
      await _pumpHeader(tester);

      await tester.tap(find.text('Logout'));
      await tester.pumpAndSettle();

      expect(find.text('Log out of your account?'), findsOneWidget);
      expect(find.byIcon(Icons.logout_rounded), findsWidgets);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Log out of your account?'), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppConstants.prefToken), 'test-token');
    });

    testWidgets('confirming clears the session and lands on login', (tester) async {
      await _pumpHeader(tester);

      await tester.tap(find.text('Logout'));
      await tester.pumpAndSettle();

      // The dialog's confirm button, not the header pill.
      await tester.tap(find.widgetWithText(ElevatedButton, 'Logout'));
      await tester.pumpAndSettle();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppConstants.prefToken), isNull);
      expect(prefs.getString(AppConstants.prefUser), isNull);
      expect(find.text('LOGIN SCREEN'), findsOneWidget);
    });
  });

  group('SidebarWidget', () {
    Future<void> pumpSidebar(WidgetTester tester, {PosSection? tapped}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                SidebarWidget(
                  selectedSection: PosSection.quickSale,
                  isListView: true,
                  primarySections: kSidebarPrimarySections,
                  bottomSections: kSidebarBottomSections,
                  onSectionSelected: (_) {},
                  onToggleToList: () {},
                  onToggleToGrid: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('carries only the primary sections plus the pinned group',
        (tester) async {
      await pumpSidebar(tester);

      expect(find.text('Dashboard'), findsOneWidget);
      expect(find.text('Dine In'), findsOneWidget);
      expect(find.text('Quick Sale'), findsOneWidget);
      expect(find.text('Kitchen In'), findsOneWidget);
      expect(find.text('Printers'), findsOneWidget);
      expect(find.text('Cash Drawer'), findsOneWidget);
      expect(find.text('Close Sale'), findsOneWidget);
      expect(find.text('Account'), findsOneWidget);
    });

    testWidgets('positions Cash Drawer immediately above Close Sale in sidebar',
        (tester) async {
      PosSection? tapped;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                SidebarWidget(
                  selectedSection: PosSection.quickSale,
                  isListView: true,
                  primarySections: kSidebarPrimarySections,
                  bottomSections: kSidebarBottomSections,
                  onSectionSelected: (section) => tapped = section,
                  onToggleToList: () {},
                  onToggleToGrid: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final drawerIndex = kSidebarBottomSections.indexOf(PosSection.cashDrawer);
      final closeSaleIndex = kSidebarBottomSections.indexOf(PosSection.closeSale);
      expect(drawerIndex, isNonNegative);
      expect(closeSaleIndex, drawerIndex + 1);

      final printersRect = tester.getRect(find.text('Printers'));
      final drawerRect = tester.getRect(find.text('Cash Drawer'));
      final closeSaleRect = tester.getRect(find.text('Close Sale'));
      expect(printersRect.bottom, lessThanOrEqualTo(drawerRect.top));
      expect(drawerRect.bottom, lessThanOrEqualTo(closeSaleRect.top));

      await tester.tap(find.text('Cash Drawer'));
      expect(tapped, PosSection.cashDrawer);
    });

    testWidgets('no longer carries the sections moved into the header',
        (tester) async {
      await pumpSidebar(tester);

      expect(find.text('Sales History'), findsNothing);
      expect(find.text('Inventory'), findsNothing);
      expect(find.text('Category'), findsNothing);
      expect(find.text('Analysis'), findsNothing);
      expect(find.text('Settings'), findsNothing);
      expect(find.text('Logout'), findsNothing);
    });

    testWidgets('no longer carries its own branding', (tester) async {
      await pumpSidebar(tester);

      expect(find.text('CHILI POS'), findsNothing);
      expect(find.text('🌶️'), findsNothing);
    });

    testWidgets('carries Grid/List toggle card with MENU text removed',
        (tester) async {
      bool toggledToGrid = false;
      bool toggledToList = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                SidebarWidget(
                  selectedSection: PosSection.quickSale,
                  isListView: true,
                  primarySections: kSidebarPrimarySections,
                  bottomSections: kSidebarBottomSections,
                  onSectionSelected: (_) {},
                  onToggleToList: () => toggledToList = true,
                  onToggleToGrid: () => toggledToGrid = true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('MENU'), findsNothing);
      expect(find.byIcon(Icons.grid_view_rounded), findsOneWidget);
      expect(find.byIcon(Icons.view_list_rounded), findsOneWidget);

      await tester.tap(find.byIcon(Icons.grid_view_rounded));
      expect(toggledToGrid, isTrue);

      await tester.tap(find.byIcon(Icons.view_list_rounded));
      expect(toggledToList, isTrue);
    });

    testWidgets('shows list icon to expand menu when in grid mode',
        (tester) async {
      bool toggledToList = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                SidebarWidget(
                  selectedSection: PosSection.quickSale,
                  isListView: false,
                  primarySections: kSidebarPrimarySections,
                  bottomSections: kSidebarBottomSections,
                  onSectionSelected: (_) {},
                  onToggleToList: () => toggledToList = true,
                  onToggleToGrid: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.view_list_rounded), findsOneWidget);
      expect(find.byTooltip('Cash Drawer'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.view_list_rounded));
      expect(toggledToList, isTrue);
    });
  });
}
