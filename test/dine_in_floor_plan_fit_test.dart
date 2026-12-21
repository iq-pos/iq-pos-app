import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/dine_in_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

const _user = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Restaurant',
  username: 'Admin',
  email: 'admin@test.com',
  phone: '1234567890',
  industry: 'Restaurant',
  role: 'Admin',
);

class _FakeFloorRepo extends FloorTableRepository {
  _FakeFloorRepo(this.floors, this.tables) : super.forTesting();

  final List<FloorModel> floors;
  final List<TableModel> tables;

  @override
  Future<CachedFloorPlan> loadCached(String businessId) async =>
      CachedFloorPlan(floors: floors, tables: tables, syncedAt: DateTime.now());

  @override
  Future<FloorPlanSyncResult> syncAll({required String businessId}) async =>
      FloorPlanSyncResult.success(
        floors: floors,
        tables: tables,
        syncedAt: DateTime.now(),
      );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SocketService.instance.skipConnectionForTest = true;
    SettingsService.setMockSqliteDb(null);
    BusinessModuleService.instance.setMockConfig(
      const BusinessModuleConfig(
        businessId: '100',
        moduleDineIn: true,
        moduleQuickSale: true,
      ),
    );
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _user.toJsonString(),
      SettingsService.prefDineInTableViewKey: SettingsService.kDineInViewFloorPlan,
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
    });

    await ProductCatalog.instance.resetForTests();
    final productCache = InMemoryProductCache();
    await productCache.replaceCatalog(
      businessId: '100',
      categories: [CategoryModel(id: 1, name: 'Starters')],
      products: [
        ProductModel(id: 1, name: 'Soup', price: 9.0, categoryName: 'Starters'),
      ],
      syncedAt: DateTime.now(),
    );
    ProductRepository.instance.cache = productCache;
    ProductCatalog.instance.resolveBusinessId = () async => '100';
    await ProductCatalog.instance.ensureLoaded();
  });

  tearDown(() async {
    await SocketService.instance.disconnect();
    BusinessModuleService.instance.resetToDefault();
  });

  testWidgets('Dine-In Floor Plan fills full width without side gutters and scrolls vertically to reveal bottom tables on Windows and Android viewports', (tester) async {
    final floors = [
      FloorModel(id: 1, name: 'New Floor', canvasWidth: 1200, canvasHeight: 800),
    ];
    final tables = [
      TableModel(
        id: 1,
        floorId: 1,
        tableName: 'TL-01',
        status: 'Available',
        shape: 'Square',
        positionX: 40,
        positionY: 40,
        width: 100,
        height: 100,
        pax: 4,
      ),
      TableModel(
        id: 2,
        floorId: 1,
        tableName: 'MID-02',
        status: 'Reserved',
        shape: 'Circle',
        positionX: 540,
        positionY: 360,
        width: 120,
        height: 120,
      ),
      TableModel(
        id: 3,
        floorId: 1,
        tableName: 'FAR-03',
        status: 'Occupied',
        hasActiveOrder: true,
        shape: 'Rectangle',
        positionX: 1020,
        positionY: 700,
        width: 140,
        height: 90,
      ),
    ];

    final floorState = FloorPlanState.instance;
    await floorState.resetForTests();
    floorState.repository = _FakeFloorRepo(floors, tables);
    floorState.resolveBusinessId = () async => '100';
    await floorState.ensureLoaded();

    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: DineInScreen())),
    );
    await _settle(tester);

    for (final viewport in const [
      Size(1440, 800), // Windows wide
      Size(1280, 720), // Windows laptop
      Size(800, 1024), // Android tablet
      Size(600, 900), // Android compact
    ]) {
      tester.view.physicalSize = viewport;
      await _settle(tester);

      final scrollFinder =
          find.byKey(const Key('dine_in_floor_plan_vertical_scroll'));
      final canvasFinder = find.byKey(const Key('dine_in_floor_plan_canvas'));
      expect(scrollFinder, findsOneWidget);
      expect(canvasFinder, findsOneWidget);
      expect(find.byType(Scrollbar), findsOneWidget);

      final scrollRect = tester.getRect(scrollFinder);
      final canvasRect = tester.getRect(canvasFinder);

      // Canvas must span the full available viewport width (zero left/right empty gutters).
      expect(
        canvasRect.left,
        closeTo(scrollRect.left, 0.5),
        reason: 'Left gap detected at $viewport',
      );
      expect(
        canvasRect.right,
        closeTo(scrollRect.right, 0.5),
        reason: 'Right gap detected at $viewport',
      );

      // Scroll to the very bottom so any off-screen tables become visible.
      final scrollable = tester.widget<SingleChildScrollView>(scrollFinder);
      final ctrl = scrollable.controller!;
      if (ctrl.position.maxScrollExtent > 0) {
        ctrl.jumpTo(ctrl.position.maxScrollExtent);
        await _settle(tester);
      }

      // After scrolling to bottom, far-right/bottom table is completely visible within the viewport.
      final afterCanvasRect = tester.getRect(canvasFinder);
      for (final t in tables) {
        final tableRect =
            tester.getRect(find.byKey(ValueKey('dine_in_fp_table_${t.id}')));
        expect(
          tableRect.left,
          greaterThanOrEqualTo(afterCanvasRect.left - 0.5),
          reason: '${t.tableName} left clipped at $viewport',
        );
        expect(
          tableRect.right,
          lessThanOrEqualTo(afterCanvasRect.right + 0.5),
          reason: '${t.tableName} right clipped at $viewport',
        );
        expect(
          tableRect.bottom,
          lessThanOrEqualTo(afterCanvasRect.bottom + 0.5),
          reason: '${t.tableName} bottom clipped at $viewport',
        );
        expect(find.text(t.tableName), findsOneWidget);
      }

      final farRect = tester.getRect(find.byKey(const ValueKey('dine_in_fp_table_3')));
      expect(
        farRect.bottom,
        lessThanOrEqualTo(scrollRect.bottom + 0.5),
        reason: 'FAR-03 not reachable by bottom scroll at $viewport',
      );

      // Reset scroll back to top for next viewport check.
      ctrl.jumpTo(0);
      await _settle(tester);

      expect(find.text('Available • 4'), findsOneWidget);
      expect(find.text('Reserved'), findsOneWidget);
      expect(find.text('Occupied'), findsOneWidget);
    }
  });

  testWidgets('Dine-In Floor Plan fits all 12 zero-coordinate fallback tables completely without clipping', (tester) async {
    final floors = [
      FloorModel(id: 1, name: 'Ground Floor', canvasWidth: 1200, canvasHeight: 800),
    ];
    final tables = List.generate(
      12,
      (i) => TableModel(
        id: i + 1,
        floorId: 1,
        tableName: 'T-${i + 1}',
        status: 'Available',
        shape: i.isEven ? 'Square' : 'Rectangle',
        positionX: 0,
        positionY: 0,
        width: i.isEven ? 100 : 140,
        height: i.isEven ? 100 : 90,
      ),
    );

    final floorState = FloorPlanState.instance;
    await floorState.resetForTests();
    floorState.repository = _FakeFloorRepo(floors, tables);
    floorState.resolveBusinessId = () async => '100';
    await floorState.ensureLoaded();

    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1024, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: DineInScreen())),
    );
    await _settle(tester);

    final canvasRect =
        tester.getRect(find.byKey(const Key('dine_in_floor_plan_canvas')));
    for (final t in tables) {
      final tableRect =
          tester.getRect(find.byKey(ValueKey('dine_in_fp_table_${t.id}')));
      expect(tableRect.left, greaterThanOrEqualTo(canvasRect.left - 0.5));
      expect(tableRect.top, greaterThanOrEqualTo(canvasRect.top - 0.5));
      expect(tableRect.right, lessThanOrEqualTo(canvasRect.right + 0.5));
      expect(tableRect.bottom, lessThanOrEqualTo(canvasRect.bottom + 0.5));
      expect(find.text(t.tableName), findsOneWidget);
    }

    // Switching back to Table Grid works cleanly.
    await tester.tap(find.text('Table Grid').last);
    await _settle(tester);
    expect(find.byKey(const Key('dine_in_floor_plan_canvas')), findsNothing);
    expect(find.text('Tables — Ground Floor'), findsOneWidget);
  });
}
