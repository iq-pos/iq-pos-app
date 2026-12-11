import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/screens/floor_plan_editor_screen.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Floor Plan – + / - Resize Controls & Long Press Repositioning Tests', () {
    final testFloors = [
      FloorModel(id: 1, name: 'Ground Floor', canvasWidth: 1200, canvasHeight: 800),
      FloorModel(id: 2, name: 'Roof Top', canvasWidth: 1200, canvasHeight: 800),
    ];

    final testTables = [
      // Table 1: At (100, 100), size 100x100
      TableModel(
        id: 1,
        floorId: 1,
        tableName: 'T-01',
        status: 'Available',
        shape: 'Square',
        positionX: 100,
        positionY: 100,
        width: 100,
        height: 100,
      ),
      // Table 2: At (260, 100), size 140x90
      TableModel(
        id: 2,
        floorId: 1,
        tableName: 'T-02',
        status: 'Occupied',
        hasActiveOrder: true,
        shape: 'Rectangle',
        positionX: 260,
        positionY: 100,
        width: 140,
        height: 90,
      ),
      // Table 3: At (100, 260), size 120x120
      TableModel(
        id: 3,
        floorId: 1,
        tableName: 'T-03',
        status: 'Reserved',
        shape: 'Circle',
        positionX: 100,
        positionY: 260,
        width: 120,
        height: 120,
      ),
    ];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await FloorPlanState.instance.applySyncedFloorPlan(
        floors: testFloors,
        tables: testTables,
      );
    });

    testWidgets('Clicking a table displays + and - buttons on the table card', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1600, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: FloorPlanEditorScreen(initialFloorId: 1),
        ),
      );
      await tester.pumpAndSettle();

      // Initially no resize buttons are displayed
      expect(find.byKey(const Key('table_resize_plus_1')), findsNothing);
      expect(find.byKey(const Key('table_resize_minus_1')), findsNothing);

      // Click table T-01 on canvas
      final table01 = find.descendant(of: find.byType(AnimatedPositioned), matching: find.text('T-01'));
      await tester.tap(table01);
      await tester.pumpAndSettle();

      // + and - buttons are now visible on T-01!
      expect(find.byKey(const Key('table_resize_plus_1')), findsOneWidget);
      expect(find.byKey(const Key('table_resize_minus_1')), findsOneWidget);

      // Table 2 resize buttons are NOT shown
      expect(find.byKey(const Key('table_resize_plus_2')), findsNothing);
      expect(find.byKey(const Key('table_resize_minus_2')), findsNothing);
    });

    testWidgets('Clicking + increases table size in header without modifying its position', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: FloorPlanEditorScreen(initialFloorId: 1),
        ),
      );
      await tester.pumpAndSettle();

      // Click table T-01 (100x100 at 100, 100)
      final table01Card = find.descendant(of: find.byType(AnimatedPositioned), matching: find.text('T-01'));
      final posFinder = find.ancestor(of: table01Card, matching: find.byType(AnimatedPositioned));
      await tester.tap(table01Card);
      await tester.pumpAndSettle();

      // Tap + button in selected header
      final plusBtn = find.byKey(const Key('table_resize_plus_1'));
      expect(plusBtn, findsOneWidget);
      await tester.tap(plusBtn);
      await tester.pumpAndSettle();

      final after = tester.widget<AnimatedPositioned>(posFinder);
      expect(after.width, closeTo(120.0, 0.5));
      expect(after.height, closeTo(120.0, 0.5));
      expect(after.left, closeTo(100.0, 0.5));
      expect(after.top, closeTo(100.0, 0.5));
    });

    testWidgets('Clicking - decreases table size without modifying its position', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: FloorPlanEditorScreen(initialFloorId: 1),
        ),
      );
      await tester.pumpAndSettle();

      final table01Card = find.descendant(of: find.byType(AnimatedPositioned), matching: find.text('T-01'));
      final posFinder = find.ancestor(of: table01Card, matching: find.byType(AnimatedPositioned));
      await tester.tap(table01Card);
      await tester.pumpAndSettle();

      // Tap - button in selected header
      final minusBtn = find.byKey(const Key('table_resize_minus_1'));
      await tester.tap(minusBtn);
      await tester.pumpAndSettle();

      final after = tester.widget<AnimatedPositioned>(posFinder);
      expect(after.width, closeTo(80.0, 0.5));
      expect(after.height, closeTo(80.0, 0.5));
      expect(after.left, closeTo(100.0, 0.5));
      expect(after.top, closeTo(100.0, 0.5));
    });

    testWidgets('Table size clamps at minimum 60px when repeatedly clicking -', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: FloorPlanEditorScreen(initialFloorId: 1),
        ),
      );
      await tester.pumpAndSettle();

      final table01Card = find.descendant(of: find.byType(AnimatedPositioned), matching: find.text('T-01'));
      final posFinder = find.ancestor(of: table01Card, matching: find.byType(AnimatedPositioned));
      await tester.tap(table01Card);
      await tester.pumpAndSettle();

      final minusBtn = find.byKey(const Key('table_resize_minus_1'));

      // Click - multiple times: 100 -> 80 -> 60 -> clamps at 60
      await tester.tap(minusBtn);
      await tester.pumpAndSettle();
      await tester.tap(minusBtn);
      await tester.pumpAndSettle();
      await tester.tap(minusBtn);
      await tester.pumpAndSettle();

      final after = tester.widget<AnimatedPositioned>(posFinder);
      expect(after.width, closeTo(60.0, 0.5));
      expect(after.height, closeTo(60.0, 0.5));
    });

    testWidgets('Existing green swipe functionality is completely removed', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1600, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: FloorPlanEditorScreen(initialFloorId: 1),
        ),
      );
      await tester.pumpAndSettle();

      // Green expand button must not exist
      expect(find.byKey(const Key('green_expand_btn_1')), findsNothing);
      expect(find.byKey(const Key('green_expand_btn_2')), findsNothing);
      expect(find.byTooltip('Expand table'), findsNothing);

      // Tap table to select it
      await tester.tap(find.text('T-01'));
      await tester.pumpAndSettle();

      // Green corner resize handle must not exist
      expect(find.byKey(const Key('green_resize_handle_1')), findsNothing);

      // Footer mentions long-press & header + / - buttons
      expect(find.textContaining('+ / - in header'), findsOneWidget);
    });

    testWidgets('Long-press activates movable mode and drags table across canvas while quick drag without long-press leaves table fixed', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: FloorPlanEditorScreen(initialFloorId: 1),
        ),
      );
      await tester.pumpAndSettle();

      final table01Card = find.descendant(of: find.byType(AnimatedPositioned), matching: find.text('T-01'));
      final posFinder = find.ancestor(of: table01Card, matching: find.byType(AnimatedPositioned));

      // Quick drag without long-press does NOT move table
      await tester.timedDrag(table01Card, const Offset(60, 60), const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedPositioned>(posFinder).left, closeTo(100.0, 0.5));
      expect(find.text('✋ Movable'), findsNothing);

      // Long-press activates Movable mode and moves table smoothly
      final g = await tester.startGesture(tester.getCenter(table01Card));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('✋ Movable'), findsOneWidget);
      await g.moveBy(const Offset(80, 40));
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();

      final afterMove = tester.widget<AnimatedPositioned>(posFinder);
      expect(afterMove.left, closeTo(180.0, 20.0));
      expect(afterMove.top, closeTo(140.0, 20.0));
    });

    testWidgets('Selected table header resizes Rectangle table cleanly with + and - buttons', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1200, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: FloorPlanEditorScreen(initialFloorId: 1),
        ),
      );
      await tester.pumpAndSettle();

      final table02Card = find.descendant(of: find.byType(AnimatedPositioned), matching: find.text('T-02'));
      final posFinder = find.ancestor(of: table02Card, matching: find.byType(AnimatedPositioned));
      await tester.tap(table02Card);
      await tester.pumpAndSettle();

      final plusBtn = find.byKey(const Key('table_resize_plus_2'));
      expect(plusBtn, findsOneWidget);

      await tester.tap(plusBtn);
      await tester.pumpAndSettle();

      final after = tester.widget<AnimatedPositioned>(posFinder);
      expect(after.width, closeTo(160.0, 0.5));
      // Grid Snap: ON snaps 90 + 20 (110) to nearest 20px grid increment (120)
      expect(after.height, closeTo(120.0, 0.5));
    });

    testWidgets('Floor switching preserves floor plan state', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1600, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: FloorPlanEditorScreen(initialFloorId: 1),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Ground Floor'), findsOneWidget);

      // Switch floor to Roof Top
      await tester.tap(find.text('Ground Floor'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Roof Top').last);
      await tester.pumpAndSettle();

      expect(find.text('Roof Top'), findsOneWidget);
    });
  });
}
