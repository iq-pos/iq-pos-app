import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/data/business_details_sqlite.dart';
import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/data/user_sqlite.dart';
import 'package:flutter_frontend/main.dart' show resolveStartupRoute;
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/login_screen.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/screens/terminal_selection_screen.dart';
import 'package:flutter_frontend/screens/user_selection_screen.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/image_sync_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/app_header.dart';
import 'package:flutter_frontend/widgets/primary_button.dart';
import 'package:flutter_frontend/widgets/refresh_products_button.dart';
import 'package:flutter_frontend/widgets/sidebar_widget.dart';

final Uint8List _validPng = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  const adminUser = UserModel(
    id: 101,
    businessId: '988',
    companyName: 'IQ Bistro',
    ownerName: 'Santhosh',
    username: 'santhosh_admin',
    email: 'admin@iqbistro.test',
    role: 'Admin',
    status: 'Active',
    expirationDate: '2099-12-31',
  );

  const staffUser = UserModel(
    id: 202,
    businessId: '988',
    companyName: 'IQ Bistro',
    username: 'cashier_ravi',
    email: 'ravi@iqbistro.test',
    role: 'Staff',
    status: 'Active',
    expirationDate: '2099-12-31',
  );

  late Directory userDbDir;
  late Directory productDbDir;
  late Directory imagesDir;

  late List<Uri> productApiRequests;
  late List<Uri> imageDownloadRequests;

  late http.Client origAuthClient;
  late http.Client origModuleClient;
  late http.Client origTerminalClient;
  late http.Client origCashClient;
  late http.Client origProductClient;
  late http.Client origCategoryClient;
  late http.Client origSettingsClient;
  late http.Client origImageClient;
  late http.Client origOrderClient;
  late http.Client origPrinterClient;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    origAuthClient = AuthService.instance.client;
    origModuleClient = BusinessModuleService.instance.client;
    origTerminalClient = TerminalService.instance.client;
    origCashClient = CashFloatService.instance.client;
    origProductClient = ProductService.instance.client;
    origCategoryClient = CategoryService.instance.client;
    origSettingsClient = SettingsService.instance.client;
    origImageClient = ImageSyncService.instance.client;
    origOrderClient = OrderService.instance.client;
    origPrinterClient = PrinterService.instance.client;

    userDbDir = Directory.systemTemp.createTempSync('pos_users_e2e_');
    productDbDir = Directory.systemTemp.createTempSync('pos_products_e2e_');
    imagesDir = Directory.systemTemp.createTempSync('pos_images_e2e_');

    SharedPreferences.setMockInitialValues({
      SettingsService.prefShowProductImagesKey: true,
    });
    UserSqlite.inMemoryOnly = false;
    UserSqlite.directoryOverride = userDbDir.path;
    SqliteProductCache.directoryOverride = productDbDir.path;
    ImageSyncService.setImagesDirPath(imagesDir.path);
    BusinessDetailsSqlite.inMemoryOnly = true;
    PrinterSqlite.useInMemoryOnlyForTests = true;
    SocketService.instance.skipConnectionForTest = true;

    await UserSqlite.instance.resetForTests();
    await BusinessDetailsSqlite.instance.closeForTesting();
    await PrinterSqlite.instance.resetForTests();
    await TerminalService.instance.clearTerminal();
    LoginScreen.resetStartupPopup();

    ProductRepository.instance.cache = SqliteProductCache();
    ProductCatalog.instance.resolveBusinessId = () async {
      final user = await AuthService.instance.getStoredUser();
      return user?.businessId ?? '988';
    };
    await ProductCatalog.instance.resetForTests();

    BusinessModuleService.instance.setMockConfig(
      const BusinessModuleConfig(
        businessId: '988',
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleAnalyticsDashboard: true,
        modulePrinters: true,
        moduleBarcode: true,
        moduleEmailConfiguration: true,
        moduleStockManagement: true,
      ),
    );

    productApiRequests = [];
    imageDownloadRequests = [];

    final apiMock = MockClient((req) async {
      final path = req.url.path;

      if (path == AppConstants.loginEndpoint) {
        return http.Response(
          jsonEncode({
            'success': true,
            'token': 'jwt-login-101',
            'user': adminUser.toJson(),
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path == AppConstants.validateSessionEndpoint) {
        final decoded = req.body.isNotEmpty
            ? jsonDecode(req.body) as Map<String, dynamic>
            : <String, dynamic>{};
        final requestedId = decoded['user_id'];
        final selected = requestedId == staffUser.id ? staffUser : adminUser;
        return http.Response(
          jsonEncode({
            'success': true,
            'token': selected.id == staffUser.id ? 'jwt-staff-202' : 'jwt-admin-101',
            'user': selected.toJson(),
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith(AppConstants.accountModulesEndpoint)) {
        return http.Response(
          jsonEncode({
            'success': true,
            'modules': {
              'module_quick_sale': true,
              'module_dine_in': true,
            },
            'business': {'business_id': '988'},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith('/api/terminals')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'terminals': [
              {
                'id': 5,
                'business_id': '988',
                'terminal_name': 'Front Counter',
                'terminal_code': 'POS-1',
                'terminal_type': 'Primary',
                'status': 'Active',
                'print_receipt': true,
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.endsWith('/api/cash-float/status')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'isOpen': true,
            'activeShift': {'id': 1, 'status': 'Open'},
            'primaryTerminal': {
              'id': 5,
              'terminal_name': 'Front Counter',
              'terminal_type': 'Primary',
              'status': 'Active',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith('/api/products/sync-ack')) {
        productApiRequests.add(req.url);
        return http.Response('{"success":true}', 200);
      }

      if (path.startsWith('/api/products/modifiers/sync')) {
        productApiRequests.add(req.url);
        return http.Response(
          jsonEncode({
            'success': true,
            'modifiers': [],
            'modifier_sets': [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith('/api/products')) {
        productApiRequests.add(req.url);
        return http.Response(
          jsonEncode({
            'success': true,
            'products': [
              {
                'id': 10,
                'name': 'Refreshed Cold Brew',
                'sku': 'CB-10',
                'price': 6.5,
                'status': 'Active',
                'stock_status': 'InStock',
                'category_id': 1,
                'category_name': 'Drinks',
                'image_url': '/uploads/cold_brew_v2.png',
                'product_type': 'normal',
              },
            ],
            'pagination': {
              'total': 1,
              'page': 1,
              'limit': 500,
              'totalPages': 1,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith('/api/categories')) {
        productApiRequests.add(req.url);
        return http.Response(
          jsonEncode({
            'success': true,
            'categories': [
              {'id': 1, 'name': 'Drinks', 'status': 'Active'},
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith('/api/settings/sync')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'synced_at': '2026-12-01T12:00:00Z',
            'settings': {},
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      if (path.startsWith('/api/settings')) {
        return http.Response(
          jsonEncode({'success': true, 'settings': {}}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      return http.Response(
        jsonEncode({'success': true}),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    AuthService.instance.client = apiMock;
    BusinessModuleService.instance.client = apiMock;
    TerminalService.instance.client = apiMock;
    CashFloatService.instance.client = apiMock;
    ProductService.instance.client = apiMock;
    CategoryService.instance.client = apiMock;
    SettingsService.instance.client = apiMock;
    OrderService.instance.client = apiMock;
    PrinterService.instance.client = apiMock;

    ImageSyncService.instance.client = MockClient((req) async {
      imageDownloadRequests.add(req.url);
      return http.Response.bytes(
        _validPng,
        200,
        headers: {'content-type': 'image/png'},
      );
    });
  });

  tearDown(() async {
    AuthService.instance.client = origAuthClient;
    BusinessModuleService.instance.client = origModuleClient;
    TerminalService.instance.client = origTerminalClient;
    CashFloatService.instance.client = origCashClient;
    ProductService.instance.client = origProductClient;
    CategoryService.instance.client = origCategoryClient;
    SettingsService.instance.client = origSettingsClient;
    ImageSyncService.instance.client = origImageClient;
    OrderService.instance.client = origOrderClient;
    PrinterService.instance.client = origPrinterClient;

    SocketService.instance.skipConnectionForTest = false;
    await ProductCatalog.instance.resetForTests();
    await UserSqlite.instance.resetForTests();
    UserSqlite.directoryOverride = null;
    SqliteProductCache.directoryOverride = null;
    UserSqlite.inMemoryOnly = false;
    await TerminalService.instance.clearTerminal();
    await BusinessDetailsSqlite.instance.closeForTesting();
    await PrinterSqlite.instance.resetForTests();

    for (final dir in [userDbDir, productDbDir, imagesDir]) {
      try {
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  testWidgets(
    'User Selection -> Terminal Selection -> MainScreen loads SQLite/disk products & images with ZERO API calls, sets is_active=1 after terminal selection, syncs on Refresh only, and Logout switches active user',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 950);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Seed local image file + SQLite product cache (1 cached image + 1 uncached image URL)
      final cachedImgFile = File(p.join(imagesDir.path, 'product_10_1_cached.png'));
      cachedImgFile.writeAsBytesSync(_validPng);

      await SqliteProductCache().replaceCatalog(
        businessId: '988',
        products: [
          ProductModel(
            id: 10,
            name: 'Local Cold Brew',
            price: 5.0,
            status: 'Active',
            categoryId: 1,
            categoryName: 'Drinks',
            imageUrl: '/uploads/cold_brew_v1.png',
            localImagePath: cachedImgFile.path,
          ),
          ProductModel(
            id: 11,
            name: 'Uncached Latte',
            price: 4.5,
            status: 'Active',
            categoryId: 1,
            categoryName: 'Drinks',
            imageUrl: '/uploads/uncached_latte.png',
          ),
        ],
        categories: [CategoryModel(id: 1, name: 'Drinks')],
        syncedAt: DateTime(2026, 12, 1),
      );

      // Seed stored users in SQLite (both inactive prior to login/terminal selection)
      await UserSqlite.instance.upsertUser(adminUser, sessionToken: 'old-jwt-a');
      await UserSqlite.instance.upsertUser(staffUser, sessionToken: 'old-jwt-b');
      expect(await UserSqlite.instance.getActiveUser(), isNull);

      await tester.pumpWidget(
        MaterialApp(
          initialRoute: '/user-selection',
          routes: {
            '/user-selection': (_) => const UserSelectionScreen(),
            '/login': (_) => const LoginScreen(),
            '/terminal': (_) => const TerminalSelectionScreen(),
            '/main': (_) => const MainScreen(),
          },
        ),
      );
      await tester.pumpAndSettle();

      // 1. Select Admin user -> opens Terminal Selection (is_active still 0 until terminal selected)
      await tester.tap(find.byKey(Key('user_card_${adminUser.id}')));
      await tester.pumpAndSettle();

      expect(find.byType(TerminalSelectionScreen), findsOneWidget);
      expect(await UserSqlite.instance.getActiveUser(), isNull);
      expect(productApiRequests, isEmpty);
      expect(imageDownloadRequests, isEmpty);

      // 2. Select Terminal -> enters MainScreen (Quick Sale), ZERO Product & Image API calls!
      await tester.tap(find.text('Front Counter'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(MainScreen), findsOneWidget);
      expect(productApiRequests, isEmpty);
      expect(imageDownloadRequests, isEmpty);

      // Existing products & local disk image loaded from SQLite / local storage
      expect(find.text('Local Cold Brew'), findsOneWidget);
      expect(find.text('Uncached Latte'), findsOneWidget);
      expect(
        tester.widgetList<Image>(find.byType(Image)).where((img) => img.image is FileImage),
        isNotEmpty,
      );

      // Admin user is now marked is_active = 1 in SQLite and reflected across Header & Sidebar
      expect((await UserSqlite.instance.getActiveUser())?.user.id, adminUser.id);
      expect((await UserSqlite.instance.getUserById(adminUser.id))?.isActive, isTrue);
      expect((await UserSqlite.instance.getUserById(staffUser.id))?.isActive, isFalse);
      expect(find.text('santhosh_admin'), findsOneWidget);
      final adminSidebar = tester.widget<SidebarWidget>(find.byType(SidebarWidget));
      expect(adminSidebar.bottomSections, contains(PosSection.account));

      // Startup reopen with is_active=1 goes straight to /main (never /user-selection)
      expect(await resolveStartupRoute(licenseExpired: false), '/main');

      // 3. Click Header Refresh -> triggers Product API AND Image API!
      await tester.tap(find.byType(RefreshProductsButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(
        productApiRequests.any((u) => u.path.startsWith('/api/products')),
        isTrue,
      );
      expect(
        imageDownloadRequests.any((u) => u.path.contains('cold_brew_v2.png')),
        isTrue,
      );
      expect(find.text('Refreshed Cold Brew'), findsOneWidget);

      // 4. Logout from Header -> deactivates SQLite active user (is_active = 0) & opens /user-selection
      await tester.tap(find.text('Logout'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.widgetWithText(ElevatedButton, 'Logout'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(UserSelectionScreen), findsOneWidget);
      expect(await UserSqlite.instance.getActiveUser(), isNull);
      expect((await UserSqlite.instance.getUserById(adminUser.id))?.isActive, isFalse);

      // 5. Switch to Staff user -> selects Terminal -> activates Staff (is_active=1), deactivates Admin, ZERO API calls!
      productApiRequests.clear();
      imageDownloadRequests.clear();

      await tester.tap(find.byKey(Key('user_card_${staffUser.id}')));
      await tester.pumpAndSettle();
      expect(find.byType(TerminalSelectionScreen), findsOneWidget);

      await tester.tap(find.text('Front Counter'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(MainScreen), findsOneWidget);
      expect(productApiRequests, isEmpty);
      expect(imageDownloadRequests, isEmpty);

      expect((await UserSqlite.instance.getActiveUser())?.user.id, staffUser.id);
      expect((await UserSqlite.instance.getUserById(adminUser.id))?.isActive, isFalse);
      expect((await UserSqlite.instance.getUserById(staffUser.id))?.isActive, isTrue);
      expect(find.text('cashier_ravi'), findsOneWidget);
      expect(find.text('Refreshed Cold Brew'), findsOneWidget);
      final staffSidebar = tester.widget<SidebarWidget>(find.byType(SidebarWidget));
      expect(staffSidebar.bottomSections, isNot(contains(PosSection.account)));
      expect(find.byType(AppHeader), findsOneWidget);

      // Cleanup timer-bearing MainScreen
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Fresh Login with empty product cache enters MainScreen with ZERO Product or Image API calls until Header Refresh is clicked',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 950);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          initialRoute: '/login',
          routes: {
            '/login': (_) => const LoginScreen(),
            '/terminal': (_) => const TerminalSelectionScreen(),
            '/main': (_) => const MainScreen(),
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).at(0), 'santhosh_admin');
      await tester.enterText(find.byType(TextFormField).at(1), 'secret123');
      await tester.tap(find.byType(PrimaryButton));
      await tester.pumpAndSettle();

      expect(find.byType(TerminalSelectionScreen), findsOneWidget);
      expect(await UserSqlite.instance.getActiveUser(), isNull);

      await tester.tap(find.text('Front Counter'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(MainScreen), findsOneWidget);
      expect(productApiRequests, isEmpty);
      expect(imageDownloadRequests, isEmpty);
      expect(ProductCatalog.instance.products, isEmpty);
      expect((await UserSqlite.instance.getActiveUser())?.user.id, adminUser.id);

      // Manual Header Refresh now syncs products & images
      await tester.tap(find.byType(RefreshProductsButton));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(productApiRequests.any((u) => u.path.startsWith('/api/products')), isTrue);
      expect(imageDownloadRequests.any((u) => u.path.contains('cold_brew_v2.png')), isTrue);
      expect(find.text('Refreshed Cold Brew'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
