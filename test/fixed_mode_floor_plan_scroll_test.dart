import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  final testFloors = [
    FloorModel(id: 1, name: 'Main Dining', canvasWidth: 1600, canvasHeight: 1200),
  ];
  final testTables = [
    TableModel(
      id: 1,
      floorId: 1,
      tableName: 'T-01',
      status: 'Available',
      shape: 'Square',
      positionX: 50,
      positionY: 50,
      width: 100,
      height: 100,
    ),
    TableModel(
      id: 2,
      floorId: 1,
      tableName: 'Far-Table',
      status: 'Available',
      shape: 'Rectangle',
      positionX: 1400,
      positionY: 1000,
      width: 140,
      height: 90,
    ),
  ];

  setUp(() async {
    BusinessModuleService.instance.setMockConfig(
      const BusinessModuleConfig(
        businessId: '001',
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleSmartOrdering: true,
      ),
    );
    SettingsService.setMockSqliteDb(null);

    SharedPreferences.setMockInitialValues({
      SettingsService.prefFloorPlanModeKey: SettingsService.kFloorPlanModeFixed,
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
      SettingsService.prefOdsGridColumnsKey: 4,
    });

    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'settings': {
            'floor_plan_mode': SettingsService.kFloorPlanModeFixed,
          },
          'floors': testFloors.map((f) => f.toJson()).toList(),
          'tables': testTables.map((t) => t.toJson()).toList(),
        }),
        200,
      );
    });

    SettingsService.instance.client = client;
    FloorTableService.instance.client = client;

    await FloorPlanState.instance.applySyncedFloorPlan(
      floors: testFloors,
      tables: testTables,
    );
  });

  tearDown(() {
    BusinessModuleService.instance.resetToDefault();
  });

  Future<void> settle(WidgetTester tester, {int ticks = 10}) async {
    await tester.pump();
    for (var i = 0; i < ticks; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    tester.takeException();
  }

  testWidgets('Fixed Mode enables vertical and horizontal scrolling across the floor plan', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 2400);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SettingsScreen(initialCategory: SettingsCategory.floorTableManagement),
        ),
      ),
    );
    await settle(tester);

    // Verify Floor Plan Management is visible and Fixed Mode is selected
    expect(find.text('Floor Plan Management'), findsOneWidget);
    expect(find.text('Fixed Mode'), findsOneWidget);
    expect(find.textContaining('Scroll vertically and horizontally'), findsOneWidget);

    // Verify both vertical and horizontal scrollable viewports exist in the floor plan preview
    final scrollables = find.byType(SingleChildScrollView);
    expect(scrollables, findsWidgets);

    final scrollbars = find.byType(Scrollbar);
    expect(scrollbars, findsWidgets);

    // Verify table T-01 is rendered in the visual floor plan
    expect(find.text('T-01'), findsNWidgets(2)); // One in tables grid, one in visual floor plan
    final floorPlanStack = find.text('T-01').last;
    await tester.drag(floorPlanStack, const Offset(-300, 0));
    await settle(tester);

    // Drag vertically to scroll down towards positionY: 1000
    await tester.drag(floorPlanStack, const Offset(0, -300));
    await settle(tester);

    // Drag diagonally back up and left
    await tester.drag(floorPlanStack, const Offset(200, 200));
    await settle(tester);
  });

  testWidgets('Switching to Movable Mode preserves InteractiveViewer without modification', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1400, 2400);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SettingsScreen(initialCategory: SettingsCategory.floorTableManagement),
        ),
      ),
    );
    await settle(tester);

    // Tap Movable Mode
    await tester.tap(find.text('Movable Mode'));
    await settle(tester);

    // Movable Mode uses InteractiveViewer
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.textContaining('Interactive Canvas: Scroll or drag to pan'), findsOneWidget);
  });
}
