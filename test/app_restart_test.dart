import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/business_details_sqlite.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/main.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/app_restart_loading_screen.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';

Future<void> _noopRestartSequence() async {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late bool syncSettingsCalled;
  late bool posModulesCalled;
  late bool productApiCalled;
  late bool imageDownloadCalled;
  late List<String> apiCallOrder;

  setUp(() async {
    syncSettingsCalled = false;
    posModulesCalled = false;
    productApiCalled = false;
    imageDownloadCalled = false;
    apiCallOrder = [];

    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: '001',
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleAnalyticsDashboard: true,
        modulePrinters: true,
        moduleBarcode: true,
        moduleEmailConfiguration: true,
        moduleStockManagement: true,
      ),
    );

    SettingsService.setMockSqliteDb(null);
    SettingsService.instance.resetSyncInFlight();
    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    BusinessDetailsSqlite.inMemoryOnly = true;

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
    await prefs.setString(AppConstants.prefToken, 'valid_mock_jwt_token');
    await prefs.setString(
      AppConstants.prefUser,
      jsonEncode(
        UserModel(
          id: 1,
          businessId: '001',
          companyName: 'Test Restaurant',
          username: 'admin001',
          email: 'admin001@example.com',
          role: 'Admin',
        ).toJson(),
      ),
    );
    await prefs.setInt(SettingsService.prefGridColumnsKey, 4);
    await prefs.setDouble(SettingsService.prefTaxKey, 5.0);
    await prefs.setBool(SettingsService.prefRoundOffEnabledKey, true);
    await prefs.setString(SettingsService.prefRoundOffTypeKey, 'Round Up');
    await prefs.setDouble(SettingsService.prefRoundOffValueKey, 0.05);

    final mockHttpClient = MockClient((request) async {
      if (request.url.path.contains('/api/settings/sync')) {
        syncSettingsCalled = true;
        apiCallOrder.add('settings_sync');
        return http.Response(
          jsonEncode({
            'success': true,
            'settings': {
              'tax_percentage': '5.0',
              'product_grid_columns': '4',
              'round_off_enabled': 'true',
              'round_off_type': 'Round Up',
              'round_off_value': '0.05',
            },
            'floors': [],
            'tables': [],
            'payment_methods': [],
            'lan_printers': [],
          }),
          200,
        );
      }
      if (request.url.path.contains('/api/account/modules')) {
        posModulesCalled = true;
        apiCallOrder.add('pos_modules');
        return http.Response(
          jsonEncode({
            'success': true,
            'business': {
              'id': 1,
              'business_id': '001',
              'company_name': 'Test Restaurant',
              'username': 'admin001',
              'email': 'admin001@example.com',
              'phone': '1234567890',
              'industry': 'Hospitality',
              'status': 'Active',
            },
            'super_admin_permissions': {
              'module_dine_in': true,
              'module_quick_sale': true,
              'module_analytics_dashboard': true,
              'module_printers': true,
              'module_barcode': true,
              'module_email_configuration': true,
              'module_stock_management': true,
            },
            'customer_selections': {
              'module_dine_in': true,
              'module_quick_sale': true,
              'module_analytics_dashboard': true,
              'module_printers': true,
              'module_barcode': true,
              'module_email_configuration': true,
              'module_stock_management': true,
            },
            'effective_modules': {
              'module_dine_in': true,
              'module_quick_sale': true,
              'module_analytics_dashboard': true,
              'module_printers': true,
              'module_barcode': true,
              'module_email_configuration': true,
              'module_stock_management': true,
            },
          }),
          200,
        );
      }
      if (request.url.path.contains('/api/products')) {
        productApiCalled = true;
        return http.Response('{"success": true, "products": []}', 200);
      }
      if (request.url.path.contains('/uploads/')) {
        imageDownloadCalled = true;
        return http.Response('fake_image_bytes', 200);
      }
      return http.Response('{"success": true}', 200);
    });

    SettingsService.instance.client = mockHttpClient;
    BusinessModuleService.instance.client = mockHttpClient;
  });

  tearDown(() {
    BusinessModuleService.instance.resetToDefault();
    BusinessDetailsSqlite.inMemoryOnly = false;
  });

  Future<void> settle(WidgetTester tester, {int ticks = 15}) async {
    await tester.pump();
    for (var i = 0; i < ticks; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    tester.takeException();
  }

  group('Settings & POS Configuration – Restart Button Implementation', () {
    testWidgets(
      'Requirement 1 & 2: Removes "Changes in each category save independently" and adds Restart button',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SettingsScreen(),
            ),
          ),
        );
        await settle(tester);

        // 1. Verify "Changes in each category save independently" section is removed
        expect(find.text('Changes in each category save independently.'), findsNothing);
        expect(find.textContaining('save independently', findRichText: true), findsNothing);

        // 2. Verify Restart button is present in its place
        final restartBtn = find.byKey(const ValueKey('restart_app_button'));
        expect(restartBtn, findsOneWidget);
        expect(find.text('Restart'), findsWidgets);
        expect(find.byIcon(Icons.restart_alt_rounded), findsWidgets);
      },
    );

    testWidgets(
      'Clicking Restart button opens confirmation dialog and Cancel dismisses it',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SettingsScreen(),
            ),
          ),
        );
        await settle(tester);

        final restartBtn = find.byKey(const ValueKey('restart_app_button'));
        await tester.tap(restartBtn);
        await tester.pumpAndSettle();

        // Confirmation dialog is shown
        expect(find.text('Restart Application'), findsOneWidget);
        expect(
          find.text(
            'Are you sure you want to restart the application? The app will completely reinitialize all components, synchronize settings & modules, and return to the Quick Sale screen.',
          ),
          findsOneWidget,
        );

        // Verify compact dialog card width (constrained to maxWidth 400)
        final dialogCardFinder = find.byKey(const ValueKey('restart_confirmation_card'));
        expect(dialogCardFinder, findsOneWidget);
        final cardBox = tester.renderObject(dialogCardFinder) as RenderBox;
        expect(cardBox.size.width, lessThanOrEqualTo(400.0));

        // Tap Cancel
        final cancelBtn = find.byKey(const ValueKey('cancel_restart_button'));
        expect(cancelBtn, findsOneWidget);
        await tester.tap(cancelBtn);
        await tester.pumpAndSettle();

        // Dialog is closed, settings screen remains
        expect(find.text('Restart Application'), findsNothing);
        expect(find.byKey(const ValueKey('restart_app_button')), findsOneWidget);
      },
    );

    testWidgets(
      'Requirement 3: AppRestartLoadingScreen displays white screen, app logo, and loader',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: AppRestartLoadingScreen(
              minDisplayDuration: Duration(milliseconds: 500),
              onRestartSequence: _noopRestartSequence,
            ),
          ),
        );
        await tester.pump();

        // 1. Scaffold background color is pure white
        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
        expect(scaffold.backgroundColor, equals(Colors.white));

        // 2. Application logo is displayed
        final logoFinder = find.byKey(const ValueKey('restart_app_logo'));
        expect(logoFinder, findsOneWidget);
        final imageFinder = find.byType(Image);
        expect(imageFinder, findsOneWidget);
        final imageWidget = tester.widget<Image>(imageFinder);
        expect(imageWidget.image, isA<AssetImage>());
        final assetImage = imageWidget.image as AssetImage;
        expect(assetImage.assetName, equals('assets/images/IQ.png'));

        // 3. Loader is displayed below the logo
        final loaderFinder = find.byKey(const ValueKey('restart_app_loader'));
        expect(loaderFinder, findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        // Allow restart sequence to complete
        await tester.pump(const Duration(milliseconds: 600));
        await settle(tester);
      },
    );

    testWidgets(
      'Requirement 3 & Expected Behaviour: Calls POS Modules API then Settings API immediately after, does NOT call Product API or images, preserves session, and navigates to Quick Sale (/main)',
      (tester) async {
        bool navigatedToMain = false;

        await tester.pumpWidget(
          MaterialApp(
            initialRoute: '/restart',
            routes: {
              '/restart': (_) => AppRestartLoadingScreen(
                    minDisplayDuration: Duration.zero,
                    onComplete: () {
                      navigatedToMain = true;
                    },
                  ),
              '/main': (_) => const Scaffold(
                    body: Text('Quick Sale Screen Landmark'),
                  ),
            },
          ),
        );

        // Let the asynchronous restart sequence run
        await settle(tester, ticks: 25);

        // 1. Both POS Modules API and Sync Settings API were called
        expect(posModulesCalled, isTrue, reason: 'POS Modules API must be called');
        expect(syncSettingsCalled, isTrue, reason: 'Sync Settings API must be called');

        // Verify sequence: POS Modules API first, immediately followed by Settings API
        expect(
          apiCallOrder,
          equals(['pos_modules', 'settings_sync']),
          reason: 'Settings API must be called immediately after existing POS Modules API call',
        );

        // 2. Product API and image downloads are NOT triggered during settings restart
        expect(productApiCalled, isFalse, reason: 'Product API must not be called during Settings restart');
        expect(imageDownloadCalled, isFalse, reason: 'Product images must not be re-downloaded during Settings restart');

        // 3. Auth token and stored session were preserved for Quick Sale
        final isLoggedIn = await AuthService.instance.isLoggedIn();
        expect(isLoggedIn, isTrue, reason: 'Session must be retained to return to Quick Sale screen');

        // 4. Completed restart callback / navigation reached
        expect(navigatedToMain, isTrue);
      },
    );

    testWidgets(
      'AppRestartLoadingScreen with targetRoute: /login logs out and navigates to Login',
      (tester) async {
        bool navigatedToLogin = false;

        await tester.pumpWidget(
          MaterialApp(
            initialRoute: '/restart',
            routes: {
              '/restart': (_) => AppRestartLoadingScreen(
                    targetRoute: '/login',
                    minDisplayDuration: Duration.zero,
                    onComplete: () {
                      navigatedToLogin = true;
                    },
                  ),
              '/login': (_) => const Scaffold(
                    body: Text('Login Screen Landmark'),
                  ),
            },
          ),
        );

        // Let the asynchronous restart sequence run
        await settle(tester, ticks: 25);

        // Session was logged out
        final isLoggedIn = await AuthService.instance.isLoggedIn();
        expect(isLoggedIn, isFalse);
        expect(navigatedToLogin, isTrue);
      },
    );

    testWidgets(
      'Settings restart: if business license has expired, redirects to /login, logs out session, and resets startup popup',
      (tester) async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(AppConstants.prefToken, 'valid_token_123');

        // Setup mock client where POS modules returns an expired license
        final mockClient = MockClient((request) async {
          if (request.url.path.contains('/api/account/modules')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'expiration_date': '2020-01-01',
                'business_expiration_date': '2020-01-01',
                'is_license_expired': true,
                'business': {
                  'id': 1,
                  'business_id': '001',
                  'company_name': 'Expired Diner',
                  'expiration_date': '2020-01-01',
                  'business_expiration_date': '2020-01-01',
                  'is_license_expired': true,
                },
                'super_admin_permissions': {'module_quick_sale': true},
                'customer_selections': {'module_quick_sale': true},
                'effective_modules': {'module_quick_sale': true},
              }),
              200,
            );
          }
          if (request.url.path.contains('/api/settings/sync')) {
            return http.Response(
              jsonEncode({
                'success': true,
                'settings': {'tax_percentage': '5.0'},
                'floors': [],
                'tables': [],
                'payment_methods': [],
                'lan_printers': [],
              }),
              200,
            );
          }
          return http.Response('{"success": true}', 200);
        });

        BusinessModuleService.instance.client = mockClient;
        SettingsService.instance.client = mockClient;
        SettingsService.instance.resetSyncInFlight();

        await tester.pumpWidget(
          MaterialApp(
            initialRoute: '/restart',
            routes: {
              '/restart': (_) => const AppRestartLoadingScreen(
                    targetRoute: '/main',
                    minDisplayDuration: Duration.zero,
                  ),
              '/main': (_) => const Scaffold(body: Text('Main Screen')),
              '/login': (_) => const Scaffold(body: Text('Login Screen Landmark')),
            },
          ),
        );

        // Run the restart lifecycle
        await settle(tester, ticks: 30);

        // Session must be logged out due to expired license
        final isLoggedIn = await AuthService.instance.isLoggedIn();
        expect(isLoggedIn, isFalse);

        // Verify locally stored expiration date was updated in SharedPreferences & SQLite
        final storedUser = await AuthService.instance.getStoredUser();
        expect(storedUser?.expirationDate, '2020-01-01');
        final localBiz = await BusinessDetailsSqlite.instance.getBusinessDetails('001');
        expect(localBiz?.expirationDate, '2020-01-01');

        // Verify redirected to Login Screen Landmark
        expect(find.text('Login Screen Landmark'), findsOneWidget);
        expect(find.text('Main Screen'), findsNothing);
      },
    );

    testWidgets(
      'RestartWidget completely rebuilds application tree and resets to specified route',
      (tester) async {
        late BuildContext capturedContext;

        await tester.pumpWidget(
          RestartWidget(
            initialRoute: '/main',
            builder: (route) => MaterialApp(
              initialRoute: route,
              routes: {
                '/main': (ctx) {
                  capturedContext = ctx;
                  return const Scaffold(body: Text('Main Screen'));
                },
                '/login': (_) => const Scaffold(body: Text('Fresh Login Screen')),
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Main Screen'), findsOneWidget);
        expect(find.text('Fresh Login Screen'), findsNothing);

        // Trigger complete application restart via RestartWidget
        RestartWidget.restartApp(capturedContext, nextRoute: '/login');
        await tester.pumpAndSettle();

        // Previous tree is completely discarded, Fresh Login Screen is mounted
        expect(find.text('Main Screen'), findsNothing);
        expect(find.text('Fresh Login Screen'), findsOneWidget);
      },
    );

    testWidgets(
      'RestartWidget resets POSApp.navigatorKey and rebuilds tree without getting stuck',
      (tester) async {
        late BuildContext capturedContext;

        await tester.pumpWidget(
          RestartWidget(
            initialRoute: '/main',
            builder: (route) => MaterialApp(
              navigatorKey: POSApp.navigatorKey,
              initialRoute: route,
              routes: {
                '/main': (ctx) {
                  capturedContext = ctx;
                  return const Scaffold(body: Text('Main Workspace'));
                },
                '/login': (_) => const Scaffold(body: Text('Brand New Login Screen')),
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final initialKey = POSApp.navigatorKey;
        expect(find.text('Main Workspace'), findsOneWidget);

        // Call restartApp
        RestartWidget.restartApp(capturedContext, nextRoute: '/login');
        await tester.pumpAndSettle();

        // Verify navigator key was reset to a fresh instance
        expect(POSApp.navigatorKey, isNot(same(initialKey)));

        // Verify new route is properly mounted
        expect(find.text('Main Workspace'), findsNothing);
        expect(find.text('Brand New Login Screen'), findsOneWidget);
      },
    );
  });
}
