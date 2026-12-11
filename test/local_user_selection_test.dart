import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/data/business_details_sqlite.dart';
import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/data/user_sqlite.dart';
import 'package:flutter_frontend/main.dart' show resolveStartupRoute;
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/login_screen.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/screens/user_selection_screen.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/widgets/app_header.dart';
import 'package:flutter_frontend/widgets/primary_button.dart';
import 'package:flutter_frontend/widgets/sidebar_widget.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  const userA = UserModel(
    id: 101,
    businessId: '988',
    companyName: 'IQ Bistro',
    ownerName: 'Santhosh',
    username: 'santhosh_admin',
    email: 'admin@iqbistro.test',
    phone: '9876543210',
    industry: 'Restaurant',
    role: 'Admin',
    status: 'Active',
    expirationDate: '2099-12-31',
  );

  const userB = UserModel(
    id: 202,
    businessId: '988',
    companyName: 'IQ Bistro',
    username: 'cashier_ravi',
    email: 'ravi@iqbistro.test',
    role: 'Staff',
    status: 'Active',
    expirationDate: '2099-12-31',
  );

  late http.Client originalAuthClient;
  late http.Client originalModuleClient;
  late http.Client originalSettingsClient;
  late http.Client originalCashClient;

  setUp(() async {
    originalAuthClient = AuthService.instance.client;
    originalModuleClient = BusinessModuleService.instance.client;
    originalSettingsClient = SettingsService.instance.client;
    originalCashClient = CashFloatService.instance.client;

    SharedPreferences.setMockInitialValues({});
    UserSqlite.inMemoryOnly = true;
    BusinessDetailsSqlite.inMemoryOnly = true;
    PrinterSqlite.useInMemoryOnlyForTests = true;
    await UserSqlite.instance.resetForTests();
    await BusinessDetailsSqlite.instance.closeForTesting();
    await PrinterSqlite.instance.resetForTests();
    LoginScreen.resetStartupPopup();
    ProductRepository.instance.cache = InMemoryProductCache();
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
  });

  tearDown(() async {
    AuthService.instance.client = originalAuthClient;
    BusinessModuleService.instance.client = originalModuleClient;
    SettingsService.instance.client = originalSettingsClient;
    CashFloatService.instance.client = originalCashClient;
    await UserSqlite.instance.resetForTests();
    await BusinessDetailsSqlite.instance.closeForTesting();
    await PrinterSqlite.instance.resetForTests();
    UserSqlite.inMemoryOnly = false;
    BusinessDetailsSqlite.inMemoryOnly = false;
    PrinterSqlite.useInMemoryOnlyForTests = false;
    UserSqlite.directoryOverride = null;
    BusinessModuleService.instance.resetToDefault();
  });

  group('SQLite users table & deduplication', () {
    test('creates users table matching pos_dbs.users without plaintext password and preserves multiple users', () async {
      final tempDir = Directory.systemTemp.createTempSync('user_sqlite_test_');
      addTearDown(() async {
        await UserSqlite.instance.resetForTests();
        UserSqlite.directoryOverride = null;
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });

      UserSqlite.inMemoryOnly = false;
      UserSqlite.directoryOverride = tempDir.path;
      await UserSqlite.instance.resetForTests();

      await UserSqlite.instance.upsertUser(
        userA,
        sessionToken: 'token-user-a-v1',
      );
      await UserSqlite.instance.upsertUser(
        userB,
        sessionToken: 'token-user-b-v1',
      );
      // Re-upsert User A -> must update existing row by unique id without creating duplicate
      await UserSqlite.instance.upsertUser(
        UserModel(
          id: userA.id,
          businessId: userA.businessId,
          companyName: userA.companyName,
          username: 'santhosh_admin_updated',
          email: userA.email,
          role: userA.role,
          expirationDate: userA.expirationDate,
        ),
        sessionToken: 'token-user-a-v2',
      );

      final users = await UserSqlite.instance.getAllUsers();
      expect(users.length, 2);
      final byId = {for (final r in users) r.user.id: r};
      expect(byId.containsKey(101), isTrue);
      expect(byId.containsKey(202), isTrue);
      expect(byId[101]!.user.username, 'santhosh_admin_updated');
      expect(byId[101]!.sessionToken, 'token-user-a-v2');
      expect(byId[202]!.user.username, 'cashier_ravi');
      expect(byId[202]!.sessionToken, 'token-user-b-v1');

      // Inspect raw SQLite schema & confirm no plaintext `password` column exists
      await UserSqlite.instance.resetForTests();
      sqfliteFfiInit();
      final rawDb = await databaseFactoryFfi.openDatabase(
        '${tempDir.path}${Platform.pathSeparator}pos_users.db',
      );
      final cols = await rawDb.rawQuery('PRAGMA table_info(users)');
      final colNames = cols.map((c) => c['name'].toString()).toSet();
      expect(colNames, containsAll(['id', 'business_id', 'username', 'email', 'role', 'status', 'session_token', 'is_active']));
      expect(colNames.contains('password'), isFalse);
      await rawDb.close();

      // Reopen via UserSqlite and verify selective deletion removes only User A
      await UserSqlite.instance.deleteUserById(101);
      final remaining = await UserSqlite.instance.getAllUsers();
      expect(remaining.map((r) => r.user.id).toList(), [202]);
    });

    test('migrates existing v1 SQLite users table to add is_active, activates on setActiveUser, and switches cleanly', () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final tempDir = Directory.systemTemp.createTempSync('user_sqlite_v1_mig_');
      addTearDown(() async {
        await UserSqlite.instance.resetForTests();
        UserSqlite.directoryOverride = null;
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final dbPath = '${tempDir.path}${Platform.pathSeparator}pos_users.db';
      // Create legacy v1 schema without is_active and seed two existing users.
      final legacyDb = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE users (
                id INTEGER PRIMARY KEY,
                business_id TEXT NOT NULL,
                company_name TEXT,
                username TEXT NOT NULL,
                email TEXT NOT NULL,
                phone TEXT,
                industry TEXT,
                role TEXT NOT NULL DEFAULT 'Staff',
                created_at TEXT,
                status TEXT NOT NULL DEFAULT 'Active',
                updated_at TEXT,
                customer_id TEXT,
                owner_name TEXT,
                expiration_date TEXT,
                renewal_status TEXT NOT NULL DEFAULT 'None',
                license_days_remaining INTEGER,
                address TEXT,
                addr_line1 TEXT,
                addr_line2 TEXT,
                logo_path TEXT,
                renewal_date TEXT,
                module_dine_in INTEGER NOT NULL DEFAULT 0,
                module_quick_sale INTEGER NOT NULL DEFAULT 1,
                module_analytics_dashboard INTEGER NOT NULL DEFAULT 0,
                module_printers INTEGER NOT NULL DEFAULT 0,
                module_barcode INTEGER NOT NULL DEFAULT 0,
                module_email_configuration INTEGER NOT NULL DEFAULT 0,
                module_stock_management INTEGER NOT NULL DEFAULT 0,
                module_smart_ordering INTEGER NOT NULL DEFAULT 0,
                session_token TEXT,
                last_login_at TEXT
              )
            ''');
          },
        ),
      );
      await legacyDb.insert('users', {
        'id': 101,
        'business_id': '988',
        'username': 'santhosh_admin',
        'email': 'admin@iqbistro.test',
        'role': 'Admin',
        'status': 'Active',
        'session_token': 'tok-a',
      });
      await legacyDb.insert('users', {
        'id': 202,
        'business_id': '988',
        'username': 'cashier_ravi',
        'email': 'ravi@iqbistro.test',
        'role': 'Staff',
        'status': 'Active',
        'session_token': 'tok-b',
      });
      await legacyDb.close();

      UserSqlite.inMemoryOnly = false;
      UserSqlite.directoryOverride = tempDir.path;
      await UserSqlite.instance.resetForTests();

      // Reading all users triggers migration to version 2 with is_active column
      final migratedUsers = await UserSqlite.instance.getAllUsers();
      expect(migratedUsers.map((r) => r.user.id).toSet(), {101, 202});
      expect(migratedUsers.every((r) => r.isActive == false), isTrue);
      expect(await UserSqlite.instance.getActiveUser(), isNull);

      // Activate User A
      await UserSqlite.instance.setActiveUser(101);
      expect((await UserSqlite.instance.getActiveUser())?.user.id, 101);
      expect((await UserSqlite.instance.getUserById(101))?.isActive, isTrue);
      expect((await UserSqlite.instance.getUserById(202))?.isActive, isFalse);

      // Switch to User B -> deactivates User A (is_active=0) and sets User B (is_active=1)
      await UserSqlite.instance.setActiveUser(202);
      expect((await UserSqlite.instance.getActiveUser())?.user.id, 202);
      expect((await UserSqlite.instance.getUserById(101))?.isActive, isFalse);
      expect((await UserSqlite.instance.getUserById(202))?.isActive, isTrue);

      // Logout deactivates all users
      await UserSqlite.instance.deactivateAllUsers();
      expect(await UserSqlite.instance.getActiveUser(), isNull);
      expect((await UserSqlite.instance.getUserById(202))?.isActive, isFalse);

      await UserSqlite.instance.resetForTests();
      final upgradedDb = await databaseFactoryFfi.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(readOnly: true),
      );
      final cols = await upgradedDb.rawQuery('PRAGMA table_info(users)');
      expect(cols.map((c) => c['name']?.toString()).toSet(), contains('is_active'));
      await upgradedDb.close();
    });

    test('resolveStartupRoute restores active SQLite user without going to /user-selection, and routes inactive sessions to /user-selection', () async {
      // No users -> /login
      expect(
        await resolveStartupRoute(licenseExpired: false),
        '/login',
      );

      // Save User A without selecting terminal (is_active = 0) -> /user-selection
      await UserSqlite.instance.upsertUser(userA, sessionToken: 'tok-a');
      await UserSqlite.instance.upsertUser(userB, sessionToken: 'tok-b');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(AppConstants.prefToken, 'stale-tok');

      expect(
        await resolveStartupRoute(licenseExpired: false),
        '/user-selection',
      );
      // Stale token cleared when no active user exists
      expect(await AuthService.instance.isLoggedIn(), isFalse);
      expect(await UserSqlite.instance.hasUsers(), isTrue);

      // Activate User B (after terminal selection) without saved terminal -> /terminal (NOT /user-selection)
      await UserSqlite.instance.setActiveUser(userB.id);
      await TerminalService.instance.clearTerminal();
      expect(
        await resolveStartupRoute(licenseExpired: false),
        '/terminal',
      );
      expect((await AuthService.instance.getStoredUser())?.id, userB.id);
      expect(await AuthService.instance.getToken(), 'tok-b');
      expect(AuthService.instance.activeUserNotifier.value?.id, userB.id);

      // Reopen app with active User B AND saved terminal -> /main (NOT /user-selection)
      const savedTerm = TerminalModel(
        id: 12,
        businessId: '988',
        terminalName: 'Front Counter',
        terminalCode: 'POS-1',
        terminalType: 'Primary',
        status: 'Active',
      );
      await TerminalService.instance.selectTerminal(savedTerm);
      expect(
        await resolveStartupRoute(licenseExpired: false),
        '/main',
      );
      expect((await AuthService.instance.getStoredUser())?.id, userB.id);
      expect(TerminalService.instance.current?.id, 12);

      // Expired license deactivates active user and routes to /login
      expect(
        await resolveStartupRoute(licenseExpired: true),
        '/login',
      );
      expect(await UserSqlite.instance.getActiveUser(), isNull);
    });
  });

  group('UserSelectionScreen validation, adding users & multi-user switching', () {
    testWidgets('selecting stored user validates via API, updates session & navigates to Terminal Selection', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await UserSqlite.instance.upsertUser(userA, sessionToken: 'jwt-a');
      await UserSqlite.instance.upsertUser(userB, sessionToken: 'jwt-b');

      String? capturedAuthHeader;
      AuthService.instance.client = MockClient((req) async {
        if (req.url.path == AppConstants.validateSessionEndpoint) {
          capturedAuthHeader = req.headers['Authorization'];
          return http.Response(
            jsonEncode({
              'success': true,
              'token': 'jwt-b-refreshed',
              'user': userB.toJson(),
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"success":false}', 404);
      });

      final moduleMock = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'success': true,
            'modules': {'module_quick_sale': true},
            'business': {'business_id': '988'},
          }),
          200,
        );
      });
      BusinessModuleService.instance.client = moduleMock;

      await tester.pumpWidget(
        MaterialApp(
          initialRoute: '/user-selection',
          routes: {
            '/user-selection': (_) => const UserSelectionScreen(),
            '/login': (_) => const LoginScreen(),
            '/terminal': (_) => const Scaffold(body: Text('TERMINAL SELECTION')),
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Select User'), findsOneWidget);
      expect(find.text('santhosh_admin'), findsOneWidget);
      expect(find.text('cashier_ravi'), findsOneWidget);
      expect(find.byKey(const Key('user_selection_sign_in_btn')), findsOneWidget);

      await tester.tap(find.byKey(Key('user_card_${userB.id}')));
      await tester.pumpAndSettle();

      expect(capturedAuthHeader, 'Bearer jwt-b');
      expect(find.text('TERMINAL SELECTION'), findsOneWidget);

      final activeUser = await AuthService.instance.getStoredUser();
      expect(activeUser?.id, userB.id);
      expect(activeUser?.role, 'Staff');
      expect(activeUser?.isAdmin, isFalse);
      expect(await AuthService.instance.getToken(), 'jwt-b-refreshed');

      // User A must still remain stored in SQLite
      final all = await UserSqlite.instance.getAllUsers();
      expect(all.map((r) => r.user.id).toSet(), {101, 202});
    });

    testWidgets('admin password change validation failure removes only that user, shows exact message and redirects to Login', (tester) async {
      await UserSqlite.instance.upsertUser(userA, sessionToken: 'jwt-a-old');
      await UserSqlite.instance.upsertUser(userB, sessionToken: 'jwt-b');

      AuthService.instance.client = MockClient((req) async {
        if (req.url.path == AppConstants.validateSessionEndpoint) {
          return http.Response(
            jsonEncode({
              'success': false,
              'code': 'PASSWORD_CHANGED',
              'message':
                  'Your password has been changed in the Admin Panel. Please sign in again.',
            }),
            401,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"success":false}', 404);
      });

      await tester.pumpWidget(
        MaterialApp(
          initialRoute: '/user-selection',
          routes: {
            '/user-selection': (_) => const UserSelectionScreen(),
            '/login': (_) => const LoginScreen(),
            '/terminal': (_) => const Scaffold(body: Text('TERMINAL SELECTION')),
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(Key('user_card_${userA.id}')));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Your password has been changed in the Admin Panel. Please sign in again.',
        ),
        findsOneWidget,
      );
      expect(find.text('Welcome Back'), findsOneWidget);

      // Only User A was removed; User B stays stored in SQLite
      final remaining = await UserSqlite.instance.getAllUsers();
      expect(remaining.map((r) => r.user.id).toList(), [202]);
    });

    testWidgets('Sign In button opens LoginScreen, adds User B cleanly while retaining User A', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await UserSqlite.instance.upsertUser(userA, sessionToken: 'jwt-a');

      AuthService.instance.client = MockClient((req) async {
        if (req.url.path == AppConstants.loginEndpoint) {
          return http.Response(
            jsonEncode({
              'success': true,
              'token': 'jwt-b-login',
              'user': userB.toJson(),
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"success":false}', 404);
      });
      BusinessModuleService.instance.client = MockClient(
        (_) async => http.Response('{"success":true,"modules":{}}', 200),
      );

      await tester.pumpWidget(
        MaterialApp(
          initialRoute: '/user-selection',
          routes: {
            '/user-selection': (_) => const UserSelectionScreen(),
            '/login': (_) => const LoginScreen(),
            '/terminal': (_) => const Scaffold(body: Text('TERMINAL SELECTION')),
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('user_selection_sign_in_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Welcome Back'), findsOneWidget);

      await tester.enterText(find.byType(TextFormField).at(0), 'cashier_ravi');
      await tester.enterText(find.byType(TextFormField).at(1), 'secret123');
      await tester.tap(find.byType(PrimaryButton));
      await tester.pumpAndSettle();

      expect(find.text('TERMINAL SELECTION'), findsOneWidget);

      final all = await UserSqlite.instance.getAllUsers();
      expect(all.map((r) => r.user.id).toSet(), {101, 202});
      expect((await AuthService.instance.getStoredUser())?.id, 202);
    });

    testWidgets('Header Logout navigates to User Selection and switching to User B updates Admin vs Staff permissions cleanly', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Start signed in as Admin (User A), with Staff (User B) also stored days ago
      await UserSqlite.instance.upsertUser(userA, sessionToken: 'jwt-a');
      await UserSqlite.instance.upsertUser(userB, sessionToken: 'jwt-b');
      await AuthService.instance.activateSession(user: userA, token: 'jwt-a');

      AuthService.instance.client = MockClient((req) async {
        if (req.url.path == AppConstants.validateSessionEndpoint) {
          return http.Response(
            jsonEncode({
              'success': true,
              'token': 'jwt-b-fresh',
              'user': userB.toJson(),
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"success":false}', 404);
      });
      BusinessModuleService.instance.client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': true,
            'modules': {'module_quick_sale': true},
            'business': {'business_id': '988'},
          }),
          200,
        ),
      );
      SettingsService.instance.client = MockClient(
        (_) async => http.Response('{"success":true}', 200),
      );
      CashFloatService.instance.client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': true,
            'isOpen': true,
            'activeShift': null,
            'primaryTerminal': null,
          }),
          200,
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          initialRoute: '/main',
          routes: {
            '/user-selection': (_) => const UserSelectionScreen(),
            '/login': (_) => const LoginScreen(),
            '/terminal': (_) => const MainScreen(),
            '/main': (_) => const MainScreen(),
          },
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // User A (Admin) sees Account section in sidebar
      final sidebarBefore = tester.widget<SidebarWidget>(
        find.byType(SidebarWidget),
      );
      expect(sidebarBefore.bottomSections.contains(PosSection.account), isTrue);

      // Logout from Header -> opens User Selection showing both User A & User B
      await tester.tap(find.text('Logout'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.widgetWithText(ElevatedButton, 'Logout'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Select User'), findsOneWidget);
      expect(find.text('santhosh_admin'), findsOneWidget);
      expect(find.text('cashier_ravi'), findsOneWidget);

      // Select User B (Staff) -> enters POS with User B permissions (Account hidden)
      await tester.tap(find.byKey(Key('user_card_${userB.id}')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final activeAfter = await AuthService.instance.getStoredUser();
      expect(activeAfter?.id, userB.id);
      expect(activeAfter?.role, 'Staff');

      final sidebarAfter = tester.widget<SidebarWidget>(
        find.byType(SidebarWidget),
      );
      expect(sidebarAfter.bottomSections.contains(PosSection.account), isFalse);
      expect(find.byType(AppHeader), findsOneWidget);

      // Clean up MainScreen's internal clock timer before test exits
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
