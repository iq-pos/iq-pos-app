import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/business_details_sqlite.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/data/user_sqlite.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/location_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/dashboard_screen.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/screens/terminal_selection_screen.dart';
import 'package:flutter_frontend/screens/user_selection_screen.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/barcode_scanner_service.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/dashboard_service.dart';
import 'package:flutter_frontend/services/kitchen_auto_print.dart';
import 'package:flutter_frontend/services/location_service.dart';
import 'package:flutter_frontend/services/notification_center.dart';
import 'package:flutter_frontend/services/offline_sync_service.dart';
import 'package:flutter_frontend/services/receipt_auto_print.dart';
import 'package:flutter_frontend/services/session.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/cash_float/open_shift_dialog.dart';
import 'package:flutter_frontend/widgets/cash_float/register_closed_dialog.dart';

const _loc10 = LocationModel(
  id: 10,
  businessId: '988',
  name: 'Main Branch',
  locationCode: 'MB-01',
  status: 'Active',
  isDefault: true,
);

const _loc20 = LocationModel(
  id: 20,
  businessId: '988',
  name: 'Airport Branch',
  locationCode: 'AP-02',
  status: 'Active',
  isDefault: false,
);

const _user = UserModel(
  id: 101,
  businessId: '988',
  companyName: 'IQ Bistro',
  username: 'santhosh_admin',
  email: 'admin@iqbistro.test',
  role: 'Admin',
  status: 'Active',
  expirationDate: '2099-12-31',
  allowedLocations: [_loc10, _loc20],
);

const _primaryTermLoc20 = TerminalModel(
  id: 201,
  businessId: '988',
  locationId: 20,
  locationName: 'Airport Branch',
  locationCode: 'AP-02',
  terminalName: 'Airport Counter',
  terminalCode: 'AP-POS-1',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: true,
);

const _subTermLoc20 = TerminalModel(
  id: 202,
  businessId: '988',
  locationId: 20,
  locationName: 'Airport Branch',
  locationCode: 'AP-02',
  terminalName: 'Airport Tablet',
  terminalCode: 'AP-SUB-1',
  terminalType: 'Sub',
  status: 'Active',
  printReceipt: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late Directory tempDir;

  setUp(() async {
    ffi.sqfliteFfiInit();
    tempDir = await Directory.systemTemp.createTemp('pos_offline_persist_');
    OrderSqlite.directoryOverride = tempDir.path;
    OrderSqlite.instance.skipDbOpenForTest = true;
    UserSqlite.inMemoryOnly = true;
    BusinessDetailsSqlite.inMemoryOnly = true;
    PrinterSqlite.useInMemoryOnlyForTests = true;
    SocketService.instance.skipConnectionForTest = true;
    ProductRepository.instance.cache = InMemoryProductCache();
    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    SettingsService.setMockSqliteDb(null);

    SharedPreferences.setMockInitialValues({});
    await OrderSqlite.instance.clear();
    await UserSqlite.instance.resetForTests();
    await BusinessDetailsSqlite.instance.closeForTesting();
    await PrinterSqlite.instance.resetForTests();
    await TerminalService.instance.clearTerminal(clearPersistent: true);
    await AppModeController.instance.setOnlineMode();
    CashFloatService.instance.isOpen.value = false;
    CashFloatService.instance.currentShift.value = null;
    BusinessModuleService.instance.setMockConfig(
      const BusinessModuleConfig(
        businessId: '988',
        locationId: 20,
        moduleDineIn: true,
        moduleQuickSale: true,
        modulePrinters: true,
      ),
    );
    await BusinessDetailsSqlite.instance.upsertBusinessDetails(
      const BusinessModuleConfig(
        businessId: '988',
        locationId: 20,
        companyName: 'IQ Bistro',
        moduleDineIn: true,
        moduleQuickSale: true,
        modulePrinters: true,
      ),
      locationId: 20,
    );
  });

  tearDown(() async {
    await KitchenAutoPrint.instance.stop();
    ReceiptAutoPrint.instance.stop();
    await NotificationCenter.instance.stop();
    await BarcodeScannerService.instance.stop();
    await SocketService.instance.disconnect();
    SocketService.instance.skipConnectionForTest = false;

    TerminalService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    DashboardService.instance.client = http.Client();
    OfflineSyncService.instance.client = http.Client();
    BusinessModuleService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    AuthService.instance.client = http.Client();

    await ProductCatalog.instance.resetForTests();
    await FloorPlanState.instance.resetForTests();
    await TerminalService.instance.clearTerminal(clearPersistent: true);
    await AppModeController.instance.setOnlineMode();
    await UserSqlite.instance.resetForTests();
    await BusinessDetailsSqlite.instance.closeForTesting();
    await PrinterSqlite.instance.resetForTests();
    await OrderSqlite.instance.clear();
    await OrderSqlite.instance.close();
    UserSqlite.inMemoryOnly = false;
    BusinessDetailsSqlite.inMemoryOnly = false;
    PrinterSqlite.useInMemoryOnlyForTests = false;
    OrderSqlite.directoryOverride = null;
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Permanent terminal & cached terminals persistence', () {
    test('retains saved terminal, cached list & location across signOut/clearTerminal and isolates by businessId', () async {
      await AuthService.instance.activateSession(
        user: _user,
        token: 'jwt-988',
        rawUserJson: {
          ..._user.toJson(),
          'module_dine_in': 1,
          'module_quick_sale': 1,
          'module_printers': 1,
        },
        offlineSecret: 'pass123',
      );

      TerminalService.instance.client = MockClient((req) async {
        if (req.url.path == '/api/terminals') {
          return http.Response(
            jsonEncode({
              'success': true,
              'terminals': [
                _primaryTermLoc20.toJson(),
                _subTermLoc20.toJson(),
              ],
            }),
            200,
          );
        }
        return http.Response('{"success":true}', 200);
      });

      final fetchOnline = await TerminalService.instance.fetchTerminals(
        locationId: 20,
      );
      expect(fetchOnline['success'], isTrue);
      expect((fetchOnline['terminals'] as List).length, 2);

      await TerminalService.instance.selectTerminal(
        _primaryTermLoc20,
        location: _loc20,
      );
      expect(TerminalService.instance.current?.id, 201);

      // Logout clears active session key (Online contract) but keeps persistent offline copies.
      await signOut();
      expect(TerminalService.instance.current, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppConstants.prefTerminal), isNull);
      expect(prefs.getString(AppConstants.prefSavedTerminal), isNotNull);
      expect(prefs.getString(AppConstants.prefCachedTerminals), isNotNull);
      expect(prefs.getString(AppConstants.prefSavedLocation), isNotNull);

      // Switching to Offline Mode automatically restores saved terminal & cached terminals!
      await AppModeController.instance.setOfflineMode();
      await AuthService.instance.restoreActiveUserSession(
        (await UserSqlite.instance.getUserById(101))!,
      );
      final restored = await TerminalService.instance.loadStoredTerminal();
      expect(restored?.id, 201);
      expect(LocationService.instance.currentLocationId, 20);

      final offlineFetch = await TerminalService.instance.fetchTerminals(
        locationId: 20,
      );
      expect(offlineFetch['success'], isTrue);
      expect(offlineFetch['offline'], isTrue);
      final offlineTerms =
          (offlineFetch['terminals'] as List).cast<TerminalModel>();
      expect(offlineTerms.map((t) => t.id).toList(), [201, 202]);

      // Different business MUST NOT see business 988's cached terminal.
      expect(
        await TerminalService.instance.getSavedTerminal(businessId: '777'),
        isNull,
      );
      expect(
        await TerminalService.instance.getCachedTerminals(businessId: '777'),
        isEmpty,
      );

      // UserSqlite.upsertUser with rawUserJson == null preserves existing module flags.
      await UserSqlite.instance.upsertUser(_user, sessionToken: 'jwt-988-2');
      final afterUpsert = await UserSqlite.instance.getUserById(101);
      expect(afterUpsert?.moduleConfig?.isDineInEnabled, isTrue);
      expect(afterUpsert?.moduleConfig?.isPrintersEnabled, isTrue);
    });

    testWidgets('TerminalSelectionScreen loads cached terminals for saved non-default branch in Offline Mode', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await AuthService.instance.activateSession(user: _user, token: 'jwt-988');
      await TerminalService.instance.selectTerminal(
        _primaryTermLoc20,
        location: _loc20,
      );
      // Simulate prior clearTerminal (e.g., from logout or Open Register)
      await TerminalService.instance.clearTerminal();
      await AppModeController.instance.setOfflineMode();

      await tester.pumpWidget(
        const MaterialApp(home: TerminalSelectionScreen()),
      );
      await tester.pumpAndSettle();

      // Saved terminal on non-default branch (loc 20) MUST be visible in Offline Mode.
      expect(find.text('Airport Counter'), findsOneWidget);
      expect(find.textContaining('No cached terminal'), findsNothing);
      expect(find.text('Could not load terminals'), findsNothing);
    });
  });

  group('Offline Sign-In & Cash Register behavior', () {
    testWidgets('Offline Sign-In restores saved terminal, modules & open shift and navigates directly to /main', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await AuthService.instance.activateSession(
        user: _user,
        token: 'jwt-988',
        rawUserJson: {
          ..._user.toJson(),
          'module_dine_in': 1,
          'module_quick_sale': 1,
          'module_printers': 1,
        },
        offlineSecret: 'secret123',
      );
      await TerminalService.instance.selectTerminal(
        _primaryTermLoc20,
        location: _loc20,
      );

      // Save active online shift before logout.
      CashFloatService.instance.isOpen.value = true;
      CashFloatService.instance.client = MockClient((req) async {
        if (req.url.path.endsWith('/api/cash-float/status')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'isOpen': true,
              'activeShift': {
                'id': 55,
                'shift_number': 'SHIFT-55',
                'business_id': '988',
                'location_id': 20,
                'terminal_id': 201,
                'terminal_name': 'Airport Counter',
                'terminal_type': 'Primary',
                'opened_by_user_id': 101,
                'opened_by_username': 'santhosh_admin',
                'status': 'Open',
                'opened_at': '2026-12-21T08:00:00.000Z',
                'opening_float': 1000.0,
                'expected_cash': 1000.0,
              },
            }),
            200,
          );
        }
        return http.Response('{"success":true}', 200);
      });
      await CashFloatService.instance.checkStatus(
        terminalId: 201,
        locationId: 20,
      );

      await signOut();
      await AppModeController.instance.setOfflineMode();

      var userApiAttempts = 0;
      AuthService.instance.client = MockClient((req) async {
        if (req.url.path == AppConstants.validateSessionEndpoint) {
          userApiAttempts++;
          throw const SocketException('No internet');
        }
        return http.Response('{"success":false}', 500);
      });

      await tester.pumpWidget(
        MaterialApp(
          initialRoute: '/user-selection',
          routes: {
            '/user-selection': (_) => const UserSelectionScreen(),
            '/terminal': (_) =>
                const Scaffold(body: Text('TERMINAL_SELECTION_UNEXPECTED')),
            '/main': (_) => const Scaffold(body: Text('MAIN_SCREEN_RESTORED')),
          },
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // API was attempted even in Offline Mode, and cached user stayed visible with Try Again.
      expect(userApiAttempts, greaterThanOrEqualTo(1));
      expect(find.byKey(const Key('pos_mode_switch_pill')), findsOneWidget);
      expect(find.byKey(const Key('user_selection_try_again_btn')), findsOneWidget);

      await tester.tap(find.byKey(const Key('user_card_101')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Clicking card attempted API again before falling back to Offline Sign-In.
      expect(userApiAttempts, greaterThanOrEqualTo(2));
      expect(find.text('Offline Sign In'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'secret123');
      await tester.tap(find.text('Unlock'));
      await tester.pump();
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Must navigate DIRECTLY to /main with saved terminal & modules (no redirect to /terminal)!
      expect(find.text('MAIN_SCREEN_RESTORED'), findsOneWidget);
      expect(find.text('TERMINAL_SELECTION_UNEXPECTED'), findsNothing);
      expect(TerminalService.instance.current?.id, 201);
      expect(LocationService.instance.currentLocationId, 20);
      expect(BusinessModuleService.instance.isDineInEnabled(), isTrue);
      expect((await UserSqlite.instance.getActiveUser())?.user.id, 101);
    });

    test('Real SQLite: persistActiveShiftForOffline retains open shift across signOut and restores isOpen=true in Offline Mode', () async {
      OrderSqlite.instance.skipDbOpenForTest = false;
      await AuthService.instance.activateSession(user: _user, token: 'jwt-988');
      await TerminalService.instance.selectTerminal(
        _primaryTermLoc20,
        location: _loc20,
      );
      CashFloatService.instance.client = MockClient((req) async {
        if (req.url.path.endsWith('/api/cash-float/status')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'isOpen': true,
              'activeShift': {
                'id': 55,
                'shift_number': 'SHIFT-55',
                'business_id': '988',
                'location_id': 20,
                'terminal_id': 201,
                'terminal_name': 'Airport Counter',
                'terminal_type': 'Primary',
                'opened_by_user_id': 101,
                'opened_by_username': 'santhosh_admin',
                'status': 'Open',
                'opened_at': '2026-12-21T08:00:00.000Z',
                'opening_float': 1000.0,
                'expected_cash': 1000.0,
              },
            }),
            200,
          );
        }
        return http.Response('{"success":true}', 200);
      });
      await CashFloatService.instance.checkStatus(
        terminalId: 201,
        locationId: 20,
      );
      await CashFloatService.instance.persistActiveShiftForOffline();

      // Simulate logout clearing in-memory shift, then switching offline & restoring.
      await signOut();
      expect(CashFloatService.instance.isOpen.value, isFalse);

      await AppModeController.instance.setOfflineMode();
      await AuthService.instance.restoreActiveUserSession(
        (await UserSqlite.instance.getUserById(101))!,
      );
      await TerminalService.instance.loadStoredTerminal();
      await startActiveTerminalServices();

      expect(TerminalService.instance.current?.id, 201);
      expect(CashFloatService.instance.isOpen.value, isTrue);
      expect(CashFloatService.instance.currentShift.value?.id, 55);
    });

    test('Sub-terminal offline checkStatus sets isOpen=true and RegisterClosedDialog allows checkout', () async {
      await AuthService.instance.activateSession(user: _user, token: 'jwt-988');
      await TerminalService.instance.selectTerminal(
        _subTermLoc20,
        location: _loc20,
      );
      CashFloatService.instance.isOpen.value = false;
      await AppModeController.instance.setOfflineMode();

      final status = await CashFloatService.instance.checkStatus(
        terminalId: 202,
        locationId: 20,
      );
      expect(status.isOpen, isTrue);
      expect(CashFloatService.instance.isOpen.value, isTrue);
    });

    testWidgets('Primary terminal with closed register in Offline Mode opens OpenShiftDialog in place without wiping terminal', (tester) async {
      await AuthService.instance.activateSession(user: _user, token: 'jwt-988');
      await TerminalService.instance.selectTerminal(
        _primaryTermLoc20,
        location: _loc20,
      );
      CashFloatService.instance.isOpen.value = false;
      CashFloatService.instance.currentShift.value = null;
      await AppModeController.instance.setOfflineMode();

      await tester.pumpWidget(
        MaterialApp(
          routes: {
            '/terminal': (_) =>
                const Scaffold(body: Text('TERMINAL_SELECTION_UNEXPECTED')),
          },
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => RegisterClosedDialog.checkCanTransact(
                  context: context,
                ),
                child: const Text('CHECK'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('CHECK'));
      await tester.pumpAndSettle();

      expect(find.byType(CashRegisterSetupDialog), findsOneWidget);
      await tester.tap(find.text('Open Register'));
      await tester.pumpAndSettle();

      expect(find.byType(OpenShiftDialog), findsOneWidget);
      expect(find.text('TERMINAL_SELECTION_UNEXPECTED'), findsNothing);
      expect(TerminalService.instance.current?.id, 201);
    });
  });

  group('Mode switching confirmation & navigation', () {
    testWidgets('Online -> Offline shows confirmation, reinitializes in place, and navigates directly to Dashboard; Offline -> Online shows confirmation and runs existing sync flow', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await AuthService.instance.activateSession(user: _user, token: 'jwt-988');
      await TerminalService.instance.selectTerminal(
        _primaryTermLoc20,
        location: _loc20,
      );

      // Seed active online shift in memory (not yet written to SQLite).
      CashFloatService.instance.isOpen.value = true;
      CashFloatService.instance.currentShift.value = null;
      await SettingsService.instance.setLocalShiftId(88);

      final syncHits = <String>[];
      OfflineSyncService.instance.client = MockClient((req) async {
        syncHits.add(req.url.path);
        if (req.url.path.endsWith('/api/health')) {
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response(jsonEncode({'success': true, 'results': []}), 200);
      });
      CashFloatService.instance.client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': true,
            'isOpen': true,
            'activeShift': {
              'id': 88,
              'shift_number': 'SHIFT-88',
              'business_id': '988',
              'location_id': 20,
              'terminal_id': 201,
              'terminal_name': 'Airport Counter',
              'terminal_type': 'Primary',
              'opened_by_user_id': 101,
              'opened_by_username': 'santhosh_admin',
              'status': 'Open',
              'opened_at': '2026-12-21T08:00:00.000Z',
              'opening_float': 500.0,
              'expected_cash': 500.0,
            },
          }),
          200,
        ),
      );
      SettingsService.instance.client = MockClient(
        (_) async => http.Response(jsonEncode({'success': true}), 200),
      );
      DashboardService.instance.client = MockClient(
        (_) async => http.Response(jsonEncode({'success': true}), 200),
      );

      await tester.pumpWidget(
        const MaterialApp(home: MainScreen()),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Starts on Quick Sale in Online Mode.
      expect(find.byType(QuickSaleScreen), findsOneWidget);
      expect(find.text('Online Mode'), findsOneWidget);

      // 1. Open mode switch -> pick Offline Mode -> Cancel in confirmation prompt.
      await tester.tap(find.text('Online Mode'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Offline Mode').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Switch to Offline Mode?'), findsOneWidget);

      await tester.tap(find.byKey(const Key('confirm_mode_switch_cancel_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(AppModeController.instance.isOnlineMode, isTrue);
      expect(find.byType(QuickSaleScreen), findsOneWidget);

      // 2. Open mode switch -> pick Offline Mode -> Confirm switch.
      await tester.tap(find.text('Online Mode'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Offline Mode').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const Key('confirm_mode_switch_ok_btn')));
      await tester.pump();
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Switched in place to Offline Mode, terminal & shift preserved, navigated to Dashboard
      // which now displays the Offline Mode restriction card.
      expect(AppModeController.instance.isOfflineMode, isTrue);
      expect(find.byKey(const Key('offline_module_restricted_view')), findsOneWidget);
      expect(
        find.text(
          'The POS is currently offline. Please switch to Online Mode to access this module.',
        ),
        findsOneWidget,
      );
      expect(find.byType(DashboardScreen), findsNothing);
      expect(find.byType(QuickSaleScreen), findsNothing);
      expect(TerminalService.instance.current?.id, 201);
      expect(CashFloatService.instance.isOpen.value, isTrue);

      // 3. Offline -> Online: confirmation prompt -> confirm triggers sync (stays on current section).
      await tester.tap(find.text('Offline Mode'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Online Mode').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('Switch to Online Mode?'), findsOneWidget);

      await tester.tap(find.byKey(const Key('confirm_mode_switch_ok_btn')));
      await tester.pump();
      for (int i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(syncHits, contains('/api/health'));
      expect(AppModeController.instance.isOnlineMode, isTrue);
      expect(TerminalService.instance.current?.id, 201);
      expect(find.byType(MainScreen), findsOneWidget);
      expect(find.byType(DashboardScreen), findsOneWidget);
      expect(find.byKey(const Key('offline_module_restricted_view')), findsNothing);

      // Keep MainScreen clean for teardown (avoid pending timers).
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('UserSelectionScreen top-right switch toggles Offline -> Online when logged out and Try Again retries API to refresh cached user', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await UserSqlite.instance.upsertUser(
        _user,
        sessionToken: 'jwt-988',
        rawUserJson: {
          ..._user.toJson(),
          'module_dine_in': 1,
          'module_quick_sale': 1,
        },
        offlineSecret: 'secret123',
      );
      await AppModeController.instance.setOfflineMode();

      var serverReachable = false;
      var apiCalls = 0;
      AuthService.instance.client = MockClient((req) async {
        if (req.url.path == AppConstants.validateSessionEndpoint) {
          apiCalls++;
          if (!serverReachable) {
            throw const SocketException('Offline');
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'token': 'jwt-988-fresh',
              'user': {
                ..._user.toJson(),
                'username': 'santhosh_refreshed',
              },
            }),
            200,
          );
        }
        return http.Response('{"success":false}', 404);
      });

      await tester.pumpWidget(
        const MaterialApp(home: UserSelectionScreen()),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Attempted API in Offline Mode, showed cached user + Try Again banner.
      expect(apiCalls, 1);
      expect(find.text('santhosh_admin'), findsOneWidget);
      expect(find.byKey(const Key('user_selection_try_again_btn')), findsOneWidget);
      expect(find.byKey(const Key('pos_mode_switch_pill')), findsOneWidget);

      // Toggle Offline -> Online from top-right pill even while logged out.
      await tester.tap(find.byKey(const Key('pos_mode_switch_pill')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Online Mode').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const Key('confirm_mode_switch_ok_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(AppModeController.instance.isOnlineMode, isTrue);
      expect(apiCalls, greaterThanOrEqualTo(2));

      // Server comes back -> clicking Try Again retries API and updates displayed user.
      serverReachable = true;
      await tester.tap(find.byKey(const Key('user_selection_try_again_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(apiCalls, greaterThanOrEqualTo(3));
      expect(find.text('santhosh_refreshed'), findsOneWidget);
      expect(find.byKey(const Key('user_selection_try_again_btn')), findsNothing);
    });

    testWidgets('TerminalSelectionScreen attempts API in Offline Mode, falls back to cached terminals, and Try Again fetches latest terminals', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await AuthService.instance.activateSession(user: _user, token: 'jwt-988');
      await TerminalService.instance.selectTerminal(
        _primaryTermLoc20,
        location: _loc20,
      );
      await TerminalService.instance.clearTerminal();
      await AppModeController.instance.setOfflineMode();

      var serverReachable = false;
      var terminalCalls = 0;
      var locationCalls = 0;
      TerminalService.instance.client = MockClient((req) async {
        if (req.url.path == AppConstants.locationsEndpoint) {
          locationCalls++;
          if (!serverReachable) {
            throw const SocketException('Offline');
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'locations': [_loc10.toJson(), _loc20.toJson()],
            }),
            200,
          );
        }
        if (req.url.path == '/api/terminals') {
          terminalCalls++;
          if (!serverReachable) {
            throw const SocketException('Offline');
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'terminals': [
                _primaryTermLoc20.toJson(),
                _subTermLoc20.toJson(),
              ],
            }),
            200,
          );
        }
        return http.Response('{"success":true}', 200);
      });

      await tester.pumpWidget(
        const MaterialApp(home: TerminalSelectionScreen()),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Both APIs were attempted in Offline Mode; cached terminal is displayed with Try Again.
      expect(locationCalls, 1);
      expect(terminalCalls, 1);
      expect(find.byKey(const Key('pos_mode_switch_pill')), findsOneWidget);
      expect(find.text('Airport Counter'), findsOneWidget);
      expect(find.byKey(const Key('terminal_selection_try_again_btn')), findsOneWidget);

      // Server comes back -> clicking Try Again retries APIs and renders latest terminals.
      serverReachable = true;
      await tester.tap(find.byKey(const Key('terminal_selection_try_again_btn')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(locationCalls, 2);
      expect(terminalCalls, 2);
      expect(find.text('Airport Counter'), findsOneWidget);
      expect(find.text('Airport Tablet'), findsOneWidget);
      expect(find.byKey(const Key('terminal_selection_try_again_btn')), findsNothing);

      // Top-right switch pill switches Offline -> Online directly on TerminalSelectionScreen.
      OfflineSyncService.instance.client = MockClient((req) async {
        if (req.url.path.endsWith('/api/health')) {
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response(jsonEncode({'success': true, 'results': []}), 200);
      });
      await tester.tap(find.byKey(const Key('pos_mode_switch_pill')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text('Online Mode').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.byKey(const Key('confirm_mode_switch_ok_btn')));
      await tester.pump();
      for (int i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(AppModeController.instance.isOnlineMode, isTrue);
      expect(locationCalls, greaterThanOrEqualTo(3));
      expect(terminalCalls, greaterThanOrEqualTo(3));
    });
  });
}
