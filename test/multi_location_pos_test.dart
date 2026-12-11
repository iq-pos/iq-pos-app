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
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_cache_sqlite.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/data/user_sqlite.dart';
import 'package:flutter_frontend/main.dart' show resolvePostUpdateStartupRoute;
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/models/location_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/login_screen.dart';
import 'package:flutter_frontend/screens/terminal_selection_screen.dart';
import 'package:flutter_frontend/services/analytics_service.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/barcode_scanner_service.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/coupon_service.dart';
import 'package:flutter_frontend/services/customer_service.dart';
import 'package:flutter_frontend/services/dashboard_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/kitchen_auto_print.dart';
import 'package:flutter_frontend/services/location_service.dart';
import 'package:flutter_frontend/services/notification_center.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/product_lookup_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/receipt_auto_print.dart';
import 'package:flutter_frontend/services/report_service.dart';
import 'package:flutter_frontend/services/sales_commission_service.dart';
import 'package:flutter_frontend/services/session.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/widgets/app_dropdown.dart';
import 'package:flutter_frontend/widgets/app_header.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  const testUser = UserModel(
    id: 42,
    businessId: '988',
    companyName: 'IQ Multi-Branch Bistro',
    ownerName: 'Santhosh',
    username: 'branch_mgr',
    email: 'mgr@iqbistro.test',
    role: 'Admin',
    status: 'Active',
    expirationDate: '2099-12-31',
  );

  final sampleLocations = <Map<String, dynamic>>[
    {
      'id': 10,
      'business_id': '988',
      'name': 'Downtown Flagship',
      'location_code': 'DT-01',
      'status': 'Active',
      'is_default': 1,
    },
    {
      'id': 20,
      'business_id': '988',
      'name': 'Airport Concourse',
      'location_code': 'AP-02',
      'status': 'Active',
      'is_default': 0,
    },
    {
      'id': 30,
      'business_id': '988',
      'name': 'Marina Bay',
      'location_code': 'MB-03',
      'status': 'Active',
      'is_default': 0,
    },
    {
      'id': 40,
      'business_id': '988',
      'name': 'Westside Mall',
      'location_code': 'WM-04',
      'status': 'Active',
      'is_default': 0,
    },
  ];

  final terminalsByLoc = <int, List<Map<String, dynamic>>>{
    10: [
      {
        'id': 101,
        'business_id': '988',
        'location_id': 10,
        'location_name': 'Downtown Flagship',
        'location_code': 'DT-01',
        'terminal_name': 'Downtown Counter',
        'terminal_code': 'DT-POS-1',
        'terminal_type': 'Primary',
        'status': 'Active',
        'print_receipt': true,
      },
      {
        'id': 102,
        'business_id': '988',
        'location_id': 10,
        'location_name': 'Downtown Flagship',
        'location_code': 'DT-01',
        'terminal_name': 'Downtown Handheld',
        'terminal_code': 'DT-SUB-1',
        'terminal_type': 'Sub',
        'status': 'Active',
        'print_receipt': true,
      },
    ],
    20: [
      {
        'id': 201,
        'business_id': '988',
        'location_id': 20,
        'location_name': 'Airport Concourse',
        'location_code': 'AP-02',
        'terminal_name': 'Airport Primary',
        'terminal_code': 'AP-POS-1',
        'terminal_type': 'Primary',
        'status': 'Active',
        'print_receipt': true,
      },
      {
        'id': 202,
        'business_id': '988',
        'location_id': 20,
        'location_name': 'Airport Concourse',
        'location_code': 'AP-02',
        'terminal_name': 'Airport Runner',
        'terminal_code': 'AP-SUB-1',
        'terminal_type': 'Sub',
        'status': 'Active',
        'print_receipt': true,
      },
    ],
    30: [
      {
        'id': 301,
        'business_id': '988',
        'location_id': 30,
        'location_name': 'Marina Bay',
        'location_code': 'MB-03',
        'terminal_name': 'Marina Primary',
        'terminal_code': 'MB-POS-1',
        'terminal_type': 'Primary',
        'status': 'Active',
        'print_receipt': true,
      },
    ],
    40: [
      {
        'id': 401,
        'business_id': '988',
        'location_id': 40,
        'location_name': 'Westside Mall',
        'location_code': 'WM-04',
        'terminal_name': 'Westside Kiosk',
        'terminal_code': 'WM-POS-1',
        'terminal_type': 'Primary',
        'status': 'Active',
        'print_receipt': true,
      },
    ],
  };

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    SettingsService.instance.resetSyncInFlight();
    UserSqlite.inMemoryOnly = true;
    BusinessDetailsSqlite.inMemoryOnly = true;
    PrinterSqlite.useInMemoryOnlyForTests = true;
    OrderSqlite.instance.skipDbOpenForTest = true;
    ProductRepository.instance.cache = InMemoryProductCache();
    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    SocketService.instance.skipConnectionForTest = true;
    LoginScreen.resetStartupPopup();

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-jwt-988',
      AppConstants.prefUser: testUser.toJsonString(),
    });

    await UserSqlite.instance.resetForTests();
    await BusinessDetailsSqlite.instance.closeForTesting();
    await PrinterSqlite.instance.resetForTests();
    await OrderSqlite.instance.clear();
    await TerminalService.instance.clearTerminal();
    await LocationService.instance.clearLocation();
    TerminalService.instance.consumeStartupNotice();
    CashFloatService.instance.isOpen.value = false;
    CashFloatService.instance.currentShift.value = null;
    LocationService.instance.client = null;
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
        moduleSmartOrdering: true,
        moduleSalesCommission: true,
      ),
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
    LocationService.instance.client = null;
    CashFloatService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    BusinessModuleService.instance.client = http.Client();
    ProductService.instance.client = http.Client();
    CategoryService.instance.client = http.Client();
    ProductLookupService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
    DashboardService.instance.client = http.Client();
    ReportService.instance.client = http.Client();
    AnalyticsService.instance.client = http.Client();
    SalesCommissionService.instance.client = http.Client();
    FloorTableService.instance.client = http.Client();
    CustomerService.instance.client = http.Client();
    CouponService.instance.client = http.Client();
    AuthService.instance.client = http.Client();

    await ProductCatalog.instance.resetForTests();
    await FloorPlanState.instance.resetForTests();
    await TerminalService.instance.clearTerminal();
    await LocationService.instance.clearLocation();
  });

  group('LocationService & LocationModel', () {
    test('parses active locations, handles 401 unauthorized, and falls back on 404', () async {
      LocationService.instance.client = MockClient((req) async {
        expect(req.url.path, AppConstants.locationsEndpoint);
        expect(req.headers.containsKey('X-Location-Id'), isFalse);
        return http.Response(
          jsonEncode({
            'success': true,
            'default_location_id': 20,
            'locations': [
              ...sampleLocations,
              {
                'id': 99,
                'business_id': '988',
                'name': 'Closed Branch',
                'location_code': 'CL-99',
                'status': 'Inactive',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final res = await LocationService.instance.fetchActiveLocations(businessId: '988');
      expect(res.success, isTrue);
      expect(res.supported, isTrue);
      expect(res.locations.map((l) => l.id).toList(), [10, 20, 30, 40]);
      final picked = LocationService.instance.pickInitialLocation(
        res.locations,
        serverDefaultId: res.defaultLocationId,
      );
      expect(picked?.id, 20);

      // Default falls back to isDefault when serverDefaultId is omitted.
      final pickedByFlag = LocationService.instance.pickInitialLocation(res.locations);
      expect(pickedByFlag?.id, 10);

      // 403 unauthorized -> surfaces unauthorized block.
      LocationService.instance.client = MockClient(
        (_) async => http.Response(
          jsonEncode({'success': false, 'message': 'Location access revoked'}),
          403,
        ),
      );
      final denied = await LocationService.instance.fetchActiveLocations(businessId: '988');
      expect(denied.unauthorized, isTrue);
      expect(denied.message, 'Location access revoked');

      // 404 legacy server -> supported: false fallback.
      LocationService.instance.client = MockClient(
        (_) async => http.Response('{"success":false}', 404),
      );
      final legacy = await LocationService.instance.fetchActiveLocations(businessId: '988');
      expect(legacy.success, isTrue);
      expect(legacy.supported, isFalse);
    });
  });

  group('TerminalSelectionScreen Multi-Location Flow', () {
    testWidgets(
      'auto-selects first default location, reloads terminals on dropdown switch, blocks Subterminal on closed branch register, and commits IDs only on terminal selection',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1280, 960);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final capturedTerminalQueries = <String>[];
        final capturedCashHeaders = <Map<String, String>>[];
        final capturedCashQueries = <Map<String, String>>[];
        var airportShiftOpen = false;

        final mockClient = MockClient((req) async {
          if (req.url.path == AppConstants.locationsEndpoint) {
            return http.Response(
              jsonEncode({
                'success': true,
                'locations': sampleLocations,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.url.path == '/api/terminals') {
            capturedTerminalQueries.add(req.url.query);
            final locId = int.tryParse(req.url.queryParameters['location_id'] ?? '') ?? 10;
            return http.Response(
              jsonEncode({
                'success': true,
                'terminals': terminalsByLoc[locId] ?? const [],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.url.path == '/api/cash-float/status') {
            capturedCashHeaders.add(Map<String, String>.from(req.headers));
            capturedCashQueries.add(Map<String, String>.from(req.url.queryParameters));
            final locId = int.tryParse(req.url.queryParameters['location_id'] ?? '');
            final isOpen = locId == 20 ? airportShiftOpen : true;
            return http.Response(
              jsonEncode({
                'success': true,
                'isOpen': isOpen,
                'activeShift': isOpen ? {'id': 501, 'status': 'Open'} : null,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{"success":true}', 200);
        });

        TerminalService.instance.client = mockClient;
        CashFloatService.instance.client = mockClient;
        SettingsService.instance.client = mockClient;
        BusinessModuleService.instance.client = mockClient;
        FloorTableService.instance.client = mockClient;

        await tester.pumpWidget(
          MaterialApp(
            home: const TerminalSelectionScreen(),
            routes: {
              '/main': (_) => Scaffold(
                    body: Column(
                      children: [
                        const Text('MAIN_SCREEN_READY'),
                        const SizedBox(height: 8),
                        AppHeader(
                          activeSection: PosSection.quickSale,
                          onSectionSelected: (_) {},
                        ),
                      ],
                    ),
                  ),
            },
          ),
        );
        await tester.pumpAndSettle();

        // 1. Default first active location (Downtown Flagship) is auto-selected.
        expect(find.byKey(const Key('terminal_location_dropdown')), findsOneWidget);
        expect(find.text('4 active locations'), findsOneWidget);
        expect(find.text('Downtown Counter'), findsOneWidget);
        expect(find.text('Downtown Handheld'), findsOneWidget);
        expect(find.text('Airport Primary'), findsNothing);
        expect(LocationService.instance.currentLocationId, isNull);
        expect(TerminalService.instance.current, isNull);

        // 2. Switch Location Dropdown -> Marina Bay (loc 30) reloads terminals cleanly.
        await tester.tap(find.byKey(const Key('terminal_location_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Marina Bay (MB-03)').last);
        await tester.pumpAndSettle();

        expect(find.text('Marina Primary'), findsOneWidget);
        expect(find.text('Downtown Counter'), findsNothing);
        // Switching dropdown must NOT commit LocationService until a terminal is selected.
        expect(LocationService.instance.currentLocationId, isNull);
        expect(TerminalService.instance.current, isNull);

        // 3. Switch Location Dropdown -> Airport Concourse (loc 20), tap Subterminal -> blocked!
        await tester.tap(find.byKey(const Key('terminal_location_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Airport Concourse (AP-02)').last);
        await tester.pumpAndSettle();

        expect(find.text('Airport Primary'), findsOneWidget);
        expect(find.text('Airport Runner'), findsOneWidget);

        await tester.tap(find.text('Airport Runner'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Cash Register for Airport Concourse is currently closed'),
          findsOneWidget,
        );
        expect(capturedCashHeaders.last['X-Location-Id'], '20');
        expect(capturedCashQueries.last['location_id'], '20');
        expect(LocationService.instance.currentLocationId, isNull);
        expect(TerminalService.instance.current, isNull);

        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(ElevatedButton),
          ),
        );
        await tester.pumpAndSettle();

        // 4. Open shift on Airport Concourse and tap Airport Primary -> atomically persists IDs!
        airportShiftOpen = true;
        await tester.tap(find.text('Airport Primary'));
        await tester.pump();
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(find.text('MAIN_SCREEN_READY'), findsOneWidget);
        expect(LocationService.instance.currentLocationId, 20);
        expect(LocationService.instance.currentLocationName, 'Airport Concourse');
        expect(TerminalService.instance.current?.id, 201);
        expect(TerminalService.instance.current?.locationId, 20);

        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getInt(AppConstants.prefLocationId), 20);
        expect(prefs.getString(AppConstants.prefLastCachedLocationKey), '988:20');

        // AppHeader displays passive read-only Location row when profile menu opens,
        // without asking the user to pick a location anywhere outside TerminalSelection.
        await tester.tap(find.byTooltip('Profile'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text('Location: Airport Concourse'), findsOneWidget);
        expect(find.text('Terminal: Airport Primary'), findsOneWidget);
        expect(find.byType(AppDropdown<LocationModel>), findsNothing);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'TerminalSelectionScreen loads per-location modules and blocks entering /main if selected location license is expired',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1280, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final mockClient = MockClient((req) async {
          if (req.url.path == AppConstants.locationsEndpoint) {
            return http.Response(
              jsonEncode({
                'success': true,
                'locations': sampleLocations,
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.url.path == '/api/terminals') {
            final locId =
                int.tryParse(req.url.queryParameters['location_id'] ?? '') ?? 10;
            return http.Response(
              jsonEncode({
                'success': true,
                'terminals': terminalsByLoc[locId] ?? const [],
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.url.path == '/api/cash-float/status') {
            return http.Response(
              jsonEncode({
                'success': true,
                'isOpen': true,
                'activeShift': {'id': 501, 'status': 'Open'},
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.url.path == AppConstants.accountModulesEndpoint) {
            final locId =
                int.tryParse(req.url.queryParameters['location_id'] ?? '') ?? 10;
            final isExpLoc = locId == 20;
            return http.Response(
              jsonEncode({
                'success': true,
                'location_id': locId,
                'expiration_date': isExpLoc ? '2024-01-01' : '2028-12-31',
                'is_license_expired': isExpLoc,
                'business': {
                  'business_id': '988',
                  'company_name': 'Warehouse Demo',
                  'location_id': locId,
                  'expiration_date': isExpLoc ? '2024-01-01' : '2028-12-31',
                  'is_license_expired': isExpLoc,
                },
                'effective_modules': {
                  'module_dine_in': locId == 10 ? false : true,
                  'module_quick_sale': true,
                  'module_analytics_dashboard': locId == 10 ? true : false,
                  'module_printers': false,
                  'module_barcode': false,
                  'module_email_configuration': false,
                  'module_stock_management': false,
                  'module_smart_ordering': false,
                  'module_sales_commission': locId == 10 ? false : true,
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.url.path == AppConstants.validateSessionEndpoint) {
            final bodyMap = jsonDecode(req.body) as Map<String, dynamic>;
            if (bodyMap['location_id'] == 20) {
              return http.Response(
                jsonEncode({
                  'success': false,
                  'code': 'LICENSE_EXPIRED',
                  'can_renew': true,
                  'expiration_date': '2024-01-01',
                  'renewal_status': 'None',
                  'customer_id': 'CUST-988',
                  'location_id': 20,
                  'location_name': 'Airport Concourse',
                  'business_name': 'Warehouse Demo',
                  'renewal_token': 'renew-tok-loc20',
                }),
                403,
                headers: {'content-type': 'application/json'},
              );
            }
          }
          return http.Response('{"success":true}', 200);
        });

        AuthService.instance.client = mockClient;
        TerminalService.instance.client = mockClient;
        CashFloatService.instance.client = mockClient;
        SettingsService.instance.client = mockClient;
        BusinessModuleService.instance.client = mockClient;
        FloorTableService.instance.client = mockClient;
        addTearDown(() => AuthService.instance.client = http.Client());

        await tester.pumpWidget(
          MaterialApp(
            home: const TerminalSelectionScreen(),
            routes: {
              '/main': (_) => const Scaffold(body: Text('MAIN_SCREEN_READY')),
            },
          ),
        );
        await tester.pumpAndSettle();

        // 1. Switch to Airport Concourse (loc 20, expired) and select terminal -> LicenseExpiredDialog blocks /main!
        await tester.tap(find.byKey(const Key('terminal_location_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Airport Concourse (AP-02)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Airport Primary'));
        await tester.pumpAndSettle();

        expect(find.text('License Expired'), findsOneWidget);
        expect(find.text('MAIN_SCREEN_READY'), findsNothing);
        expect(TerminalService.instance.current, isNull);

        // Dismiss dialog ('Cancel' when can_renew is true)
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // 2. Switch to Downtown Flagship (loc 10, active & distinct module config) -> enters /main with loc 10 modules!
        await tester.tap(find.byKey(const Key('terminal_location_dropdown')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Downtown Flagship (DT-01)').last);
        await tester.pumpAndSettle();

        await tester.tap(find.text('Downtown Counter'));
        await tester.pump();
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(find.text('MAIN_SCREEN_READY'), findsOneWidget);
        expect(LocationService.instance.currentLocationId, 10);
        expect(BusinessModuleService.instance.isDineInEnabled(), isFalse);
        expect(BusinessModuleService.instance.isAnalyticsEnabled(), isTrue);
        expect(BusinessModuleService.instance.isQuickSaleEnabled(), isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets(
      'single-location business disables dropdown seamlessly and 0 authorized locations blocks Staff access',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1280, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        List<Map<String, dynamic>> activeLocs = [sampleLocations.first];
        final mockClient = MockClient((req) async {
          if (req.url.path == AppConstants.locationsEndpoint) {
            return http.Response(
              jsonEncode({'success': true, 'locations': activeLocs}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (req.url.path == '/api/terminals') {
            return http.Response(
              jsonEncode({'success': true, 'terminals': terminalsByLoc[10]}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{"success":true}', 200);
        });
        TerminalService.instance.client = mockClient;

        await tester.pumpWidget(const MaterialApp(home: TerminalSelectionScreen()));
        await tester.pumpAndSettle();

        final dropdown = tester.widget<AppDropdown<LocationModel>>(
          find.byKey(const Key('terminal_location_dropdown')),
        );
        expect(dropdown.enabled, isFalse);
        expect(find.text('Downtown Counter'), findsOneWidget);
        expect(find.text('active locations'), findsNothing);

        // Now test 0 authorized locations state.
        activeLocs = [];
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(const MaterialApp(home: TerminalSelectionScreen()));
        await tester.pumpAndSettle();

        expect(find.text('No authorized locations'), findsOneWidget);
        expect(find.byKey(const Key('terminal_location_dropdown')), findsNothing);
      },
    );
  });

  group('Startup Context Validation & Restoration', () {
    test('validates saved context BEFORE module/settings sync, redirects deactivated branch to /terminal, and supports offline fallback', () async {
      await LocationService.instance.saveLocation(
        LocationModel.fromJson(sampleLocations[1]), // Airport Concourse (loc 20)
      );
      await TerminalService.instance.selectTerminal(
        TerminalModel.fromJson(terminalsByLoc[20]!.first),
        location: LocationModel.fromJson(sampleLocations[1]),
      );

      final callLog = <({String path, String? locHeader})>[];
      var allowLoc20 = true;
      var allowTerm201 = true;
      var throwOffline = false;

      final startupMock = MockClient((req) async {
        callLog.add((path: req.url.path, locHeader: req.headers['X-Location-Id']));
        if (throwOffline) {
          throw const SocketException('Offline');
        }
        if (req.url.path == AppConstants.locationsEndpoint) {
          final locs = allowLoc20
              ? sampleLocations
              : [sampleLocations[0], sampleLocations[2]];
          return http.Response(jsonEncode({'success': true, 'locations': locs}), 200);
        }
        if (req.url.path == '/api/terminals') {
          final list = allowTerm201 ? terminalsByLoc[20]! : [terminalsByLoc[20]![1]];
          return http.Response(jsonEncode({'success': true, 'terminals': list}), 200);
        }
        if (req.url.path == AppConstants.accountModulesEndpoint) {
          return http.Response(
            jsonEncode({
              'success': true,
              'business': {'business_id': '988', 'location_id': 20, 'module_quick_sale': true},
              'effective_modules': {'module_quick_sale': true},
              'expiration_date': '2099-12-31',
              'is_license_expired': false,
            }),
            200,
          );
        }
        if (req.url.path == AppConstants.syncSettingsEndpoint) {
          return http.Response(
            jsonEncode({'success': true, 'settings': {'tax_percentage': '7.5'}}),
            200,
          );
        }
        return http.Response('{"success":true}', 200);
      });

      TerminalService.instance.client = startupMock;
      BusinessModuleService.instance.client = startupMock;
      SettingsService.instance.client = startupMock;
      FloorTableService.instance.client = startupMock;

      // 1. Valid cold restart -> boots to /main with X-Location-Id: 20 on modules & settings.
      await UserSqlite.instance.upsertUser(
        testUser,
        sessionToken: 'test-jwt-988',
        isActive: true,
      );
      final okRoute = await resolvePostUpdateStartupRoute();
      expect(okRoute, '/main');
      expect(LocationService.instance.currentLocationId, 20);
      expect(TerminalService.instance.current?.id, 201);
      final modCall = callLog.firstWhere((c) => c.path == AppConstants.accountModulesEndpoint);
      final syncCall = callLog.firstWhere((c) => c.path == AppConstants.syncSettingsEndpoint);
      expect(modCall.locHeader, '20');
      expect(syncCall.locHeader, '20');

      // 2. Saved branch deactivated on server -> clears terminal, sets notice, routes to /terminal.
      allowLoc20 = false;
      final deactivatedLocRoute = await resolvePostUpdateStartupRoute();
      expect(deactivatedLocRoute, '/terminal');
      expect(TerminalService.instance.current, isNull);
      expect(
        TerminalService.instance.consumeStartupNotice(),
        contains('no longer active'),
      );

      // 3. Branch active, but terminal deactivated/reassigned -> clears terminal & redirects to /terminal.
      allowLoc20 = true;
      allowTerm201 = false;
      await TerminalService.instance.selectTerminal(
        TerminalModel.fromJson(terminalsByLoc[20]!.first),
        location: LocationModel.fromJson(sampleLocations[1]),
      );
      final removedTermRoute = await resolvePostUpdateStartupRoute();
      expect(removedTermRoute, '/terminal');
      expect(TerminalService.instance.current, isNull);
      expect(
        TerminalService.instance.consumeStartupNotice(),
        contains('no longer active'),
      );

      // 4. Offline cold start -> keeps restored branch & terminal, boots to /main.
      throwOffline = true;
      await TerminalService.instance.selectTerminal(
        TerminalModel.fromJson(terminalsByLoc[20]!.first),
        location: LocationModel.fromJson(sampleLocations[1]),
      );
      final offlineRoute = await resolvePostUpdateStartupRoute();
      expect(offlineRoute, '/main');
      expect(TerminalService.instance.current?.id, 201);
      expect(LocationService.instance.currentLocationId, 20);
    });
  });

  group('SQLite Partitioning & Branch Switch Cleanup', () {
    test('isolates SQLite catalog, floor plan, and business modules per location without record duplication', () async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      final dir = Directory.systemTemp.createTempSync('multi_loc_sqlite_');
      SqliteProductCache.directoryOverride = dir.path;
      SqliteFloorTableCache.directoryOverride = dir.path;
      BusinessDetailsSqlite.directoryOverride = dir.path;
      BusinessDetailsSqlite.inMemoryOnly = false;
      addTearDown(() async {
        await BusinessDetailsSqlite.instance.closeForTesting();
        BusinessDetailsSqlite.directoryOverride = null;
        BusinessDetailsSqlite.inMemoryOnly = true;
        SqliteProductCache.directoryOverride = null;
        SqliteFloorTableCache.directoryOverride = null;
        try {
          if (dir.existsSync()) dir.deleteSync(recursive: true);
        } catch (_) {}
      });

      final prodCache = SqliteProductCache();
      await prodCache.open();
      // Branch 10 has products [1, 2]; Branch 20 shares product 2 + has product 3.
      await prodCache.replaceCatalog(
        businessId: '988',
        locationId: 10,
        products: [
          ProductModel(id: 1, name: 'Downtown Pasta', price: 12.0),
          ProductModel(id: 2, name: 'Shared Espresso', price: 4.0),
        ],
        categories: [CategoryModel(id: 1, name: 'Mains')],
        syncedAt: DateTime(2026, 12, 7, 9),
      );
      // Re-syncing same branch 10 does not duplicate shared product ID 2.
      await prodCache.replaceCatalog(
        businessId: '988',
        locationId: 10,
        products: [
          ProductModel(id: 1, name: 'Downtown Pasta', price: 12.5),
          ProductModel(id: 2, name: 'Shared Espresso', price: 4.5),
        ],
        categories: [CategoryModel(id: 1, name: 'Mains')],
        syncedAt: DateTime(2026, 12, 7, 10),
      );
      await prodCache.replaceCatalog(
        businessId: '988',
        locationId: 20,
        products: [
          ProductModel(id: 2, name: 'Shared Espresso', price: 5.0),
          ProductModel(id: 3, name: 'Airport Croissant', price: 3.5),
        ],
        categories: [CategoryModel(id: 2, name: 'Bakery')],
        syncedAt: DateTime(2026, 12, 7, 11),
      );

      final b10Products = (await prodCache.read('988', locationId: 10)).products;
      final b20Products = (await prodCache.read('988', locationId: 20)).products;
      expect(b10Products.map((p) => p.id).toList(), [1, 2]);
      expect(b20Products.map((p) => p.id).toList(), [2, 3]);
      expect(b10Products.last.price, 4.5);
      expect(b20Products.first.price, 5.0);

      // retainOnly purges Branch 10 rows when switching exclusively to Branch 20.
      await prodCache.retainOnly('988', locationId: 20);
      expect((await prodCache.read('988', locationId: 10)).products, isEmpty);
      expect((await prodCache.read('988', locationId: 20)).products.length, 2);

      // Floor & Table partitioning check.
      final floorCache = SqliteFloorTableCache();
      await floorCache.open();
      await floorCache.replaceFloorPlan(
        businessId: '988',
        locationId: 10,
        floors: [FloorModel(id: 1, name: 'Downtown Hall', tableCount: 1)],
        tables: [
          TableModel(id: 11, floorId: 1, tableName: 'DT-1', status: 'Available'),
        ],
        syncedAt: DateTime(2026, 12, 7, 12),
      );
      await floorCache.replaceFloorPlan(
        businessId: '988',
        locationId: 20,
        floors: [FloorModel(id: 2, name: 'Gate A Lounge', tableCount: 1)],
        tables: [
          TableModel(id: 21, floorId: 2, tableName: 'AP-1', status: 'Reserved'),
        ],
        syncedAt: DateTime(2026, 12, 7, 12),
      );
      expect(
        (await floorCache.read('988', locationId: 10)).floors.single.name,
        'Downtown Hall',
      );
      expect(
        (await floorCache.read('988', locationId: 20)).tables.single.tableName,
        'AP-1',
      );
      await floorCache.retainOnly('988', locationId: 20);
      expect((await floorCache.read('988', locationId: 10)).floors, isEmpty);
      expect(
        (await floorCache.read('988', locationId: 20)).floors.single.name,
        'Gate A Lounge',
      );
      await floorCache.close();

      // Business details per location + license fallback row 0.
      await BusinessDetailsSqlite.instance.open();
      await BusinessDetailsSqlite.instance.upsertBusinessDetails(
        const BusinessModuleConfig(businessId: '988', locationId: 0, moduleDineIn: false),
        locationId: 0,
      );
      await BusinessDetailsSqlite.instance.upsertBusinessDetails(
        const BusinessModuleConfig(businessId: '988', locationId: 20, moduleDineIn: true),
        locationId: 20,
      );
      expect(
        (await BusinessDetailsSqlite.instance.getBusinessDetails('988', locationId: 20))
            ?.moduleDineIn,
        isTrue,
      );
      await BusinessDetailsSqlite.instance.retainOnly('988', locationId: 20);
      expect(
        await BusinessDetailsSqlite.instance.getBusinessDetails('988', locationId: 0),
        isNotNull,
      );
      expect(
        await BusinessDetailsSqlite.instance.getBusinessDetails('988', locationId: 20),
        isNotNull,
      );
    });

    test('switchLocationCacheIfNeeded purges stale branch caches only on branch change', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(SettingsService.prefSyncedTaxKey.toString(), 'unused');
      await prefs.setDouble(SettingsService.prefTaxKey, 9.0);
      await prefs.setString(AppConstants.prefLastCachedLocationKey, '988:10');

      // Resuming same branch (10) -> no purge!
      final sameBranch = await switchLocationCacheIfNeeded(
        businessId: '988',
        newLocationId: 10,
      );
      expect(sameBranch, isFalse);
      expect(prefs.getDouble(SettingsService.prefTaxKey), 9.0);

      // Switching from branch 10 -> branch 20 -> purges stale branch settings!
      final switched = await switchLocationCacheIfNeeded(
        businessId: '988',
        newLocationId: 20,
        isDefaultLocation: false,
      );
      expect(switched, isTrue);
      expect(prefs.containsKey(SettingsService.prefTaxKey), isFalse);
      expect(prefs.getString(AppConstants.prefLastCachedLocationKey), '988:20');
    });
  });

  group('Service Location Headers & Socket.IO Isolation', () {
    test('all core POS services send X-Location-Id & location_id and preserve multi-branch assignments on PUT', () async {
      await LocationService.instance.saveLocation(
        LocationModel.fromJson(sampleLocations[1]), // id: 20
      );
      await TerminalService.instance.selectTerminal(
        TerminalModel.fromJson(terminalsByLoc[20]!.first),
        location: LocationModel.fromJson(sampleLocations[1]),
      );

      final recorded = <http.Request>[];
      final spy = MockClient((req) async {
        recorded.add(req);
        return http.Response(
          jsonEncode({
            'success': true,
            'found': false,
            'products': [],
            'categories': [],
            'floors': [],
            'tables': [],
            'orders': [],
            'shifts': [],
            'coupons': [],
            'series': [],
            'staff': [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      ProductService.instance.client = spy;
      CategoryService.instance.client = spy;
      ProductLookupService.instance.client = spy;
      OrderService.instance.client = spy;
      DashboardService.instance.client = spy;
      ReportService.instance.client = spy;
      AnalyticsService.instance.client = spy;
      SalesCommissionService.instance.client = spy;
      CashFloatService.instance.client = spy;
      FloorTableService.instance.client = spy;
      CustomerService.instance.client = spy;
      CouponService.instance.client = spy;

      await ProductService.instance.getProducts();
      await ProductService.instance.addProduct(name: 'Fries', price: 3.0);
      await ProductService.instance.updateProduct(id: 9, name: 'Fries', price: 3.5);
      await CategoryService.instance.addCategory(name: 'Sides');
      await CategoryService.instance.updateCategory(id: 4, name: 'Sides');
      await ProductLookupService.instance.findByBarcode('123456');
      await OrderService.instance.placeOrder(
        items: const [
          {'product_id': 9, 'product_name': 'Fries', 'quantity': 1, 'unit_price': 3.5, 'total_price': 3.5},
        ],
        subtotal: 3.5,
        discountType: 'None',
        discountValue: 0.0,
        discountAmount: 0.0,
        taxPercentage: 0.0,
        taxAmount: 0.0,
        grandTotal: 3.5,
        orderStatus: 'Completed',
        orderType: 'QuickSale',
      );
      await DashboardService.instance.getSummary();
      await ReportService.instance.fetchTodaysReport();
      await AnalyticsService.instance.getAnalytics();
      await SalesCommissionService.instance.fetchStaffSummary();
      await CashFloatService.instance.fetchCurrentShiftWithStatus();
      await FloorTableService.instance.getFloorTableStatuses();
      await CustomerService.instance.lookupCustomer('999888777');
      await CouponService.instance.fetchAvailableCoupons();

      expect(recorded.length, greaterThanOrEqualTo(15));
      for (final req in recorded) {
        expect(
          req.headers['X-Location-Id'],
          '20',
          reason: '${req.method} ${req.url} missing X-Location-Id header',
        );
      }

      // PUT edits must NOT send location_id or location_ids in body (preserves Admin assignments).
      final putProduct = recorded.firstWhere(
        (r) => r.method == 'PUT' && r.url.path == '/api/products/9',
      );
      final putProdJson = jsonDecode(putProduct.body) as Map<String, dynamic>;
      expect(putProdJson.containsKey('location_id'), isFalse);
      expect(putProdJson.containsKey('location_ids'), isFalse);

      final putCat = recorded.firstWhere(
        (r) => r.method == 'PUT' && r.url.path == '/api/categories/4',
      );
      final putCatJson = jsonDecode(putCat.body) as Map<String, dynamic>;
      expect(putCatJson.containsKey('location_id'), isFalse);
      expect(putCatJson.containsKey('location_ids'), isFalse);

      // POST creates & order creation DO assign active location_id = 20.
      final postProduct = recorded.firstWhere(
        (r) => r.method == 'POST' && r.url.path == '/api/products',
      );
      expect((jsonDecode(postProduct.body) as Map)['location_id'], 20);

      final postOrder = recorded.firstWhere(
        (r) => r.method == 'POST' && r.url.path == '/api/orders',
      );
      expect((jsonDecode(postOrder.body) as Map)['location_id'], 20);
    });

    test('SocketService rejects cross-location payloads and filters branch location_ids', () async {
      final ordersReceived = <OrderEvent>[];
      final sub = SocketService.instance.onOrderChanged.listen(ordersReceived.add);
      addTearDown(sub.cancel);

      await LocationService.instance.saveLocation(
        LocationModel.fromJson(sampleLocations[1]), // id: 20
      );
      await SocketService.instance.connect();
      SocketService.instance.setConnectedBusinessIdForTest('988');
      SocketService.instance.setConnectedLocationIdForTest(20);

      // Cross-location order (loc 10) -> rejected.
      final wrongBranchAccepted = await SocketService.instance.handleIncomingEventForTest(
        'order.created',
        {
          'business_id': '988',
          'location_id': 10,
          'order_id': 701,
          'order_number': 'ORD-701',
          'terminal_id': 101,
          'terminal_name': 'Downtown Counter',
          'terminal_type': 'Primary',
          'order_type': 'QuickSale',
          'order_status': 'Completed',
        },
      );
      expect(wrongBranchAccepted, isFalse);

      // Same-location order (loc 20) -> accepted.
      final rightBranchAccepted = await SocketService.instance.handleIncomingEventForTest(
        'order.created',
        {
          'business_id': '988',
          'location_id': 20,
          'order_id': 702,
          'order_number': 'ORD-702',
          'terminal_id': 202,
          'terminal_name': 'Airport Runner',
          'terminal_type': 'Sub',
          'order_type': 'QuickSale',
          'order_status': 'Pending',
        },
      );
      expect(rightBranchAccepted, isTrue);

      // Product deleted with location_ids NOT targeting us -> rejected.
      final unrelatedDelete = await SocketService.instance.handleIncomingEventForTest(
        'product.deleted',
        {
          'business_id': '988',
          'product_id': 55,
          'location_ids': [10, 30],
        },
      );
      expect(unrelatedDelete, isFalse);

      // Product deleted with location_ids containing our branch (20) -> accepted.
      final branchDelete = await SocketService.instance.handleIncomingEventForTest(
        'product.deleted',
        {
          'business_id': '988',
          'product_id': 55,
          'location_ids': [10, 20],
        },
      );
      expect(branchDelete, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(ordersReceived.map((o) => o.orderId).toList(), [702]);
    });
  });
}
