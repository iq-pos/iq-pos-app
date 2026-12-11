import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/screens/floor_plan_editor_screen.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FloorPlanEditorScreen Tests', () {
    final testFloors = [
      FloorModel(id: 1, name: 'Ground Floor', canvasWidth: 1200, canvasHeight: 800),
      FloorModel(id: 2, name: 'First Floor', canvasWidth: 1200, canvasHeight: 800),
    ];

    final testTables = [
      TableModel(
        id: 101,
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
        id: 102,
        floorId: 1,
        tableName: 'T-02',
        status: 'Occupied',
        hasActiveOrder: true,
        shape: 'Rectangle',
        positionX: 200,
        positionY: 100,
        width: 140,
        height: 90,
      ),
      TableModel(
        id: 103,
        floorId: 1,
        tableName: 'T-03',
        status: 'Reserved',
        shape: 'Circle',
        positionX: 400,
        positionY: 200,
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

    testWidgets('renders full-screen Floor Plan Editor layout with top bar, toolbar, canvas, and footer', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: FloorPlanEditorScreen(initialFloorId: 1),
        ),
      );
      await tester.pumpAndSettle();

      // Top bar title and buttons
      expect(find.text('Floor Plan Editor'), findsOneWidget);
      expect(find.text('Back to Settings'), findsOneWidget);
      expect(find.text('Save Floor Plan'), findsOneWidget);

      // Floor dropdown
      expect(find.text('Ground Floor'), findsOneWidget);

      // Toolbar groups (W/H/X/Y inputs removed; Left/Right/Top/Bottom movement buttons present)
      expect(find.text('Layout:'), findsOneWidget);
      expect(find.text('Auto Arrange'), findsOneWidget);
      expect(find.text('Grid Snap: ON'), findsOneWidget);
      expect(find.text('Move:'), findsOneWidget);
      expect(find.byKey(const Key('move_left_btn')), findsOneWidget);
      expect(find.byKey(const Key('move_right_btn')), findsOneWidget);
      expect(find.byKey(const Key('move_top_btn')), findsOneWidget);
      expect(find.byKey(const Key('move_bottom_btn')), findsOneWidget);
      expect(find.byKey(const Key('align_center_btn')), findsOneWidget);
      expect(find.byKey(const Key('align_middle_btn')), findsOneWidget);
      expect(find.text('Table: —'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);

      // Canvas tables
      expect(find.text('T-01'), findsOneWidget);
      expect(find.text('T-02'), findsOneWidget);
      expect(find.text('T-03'), findsOneWidget);

      // Bottom footer
      expect(find.textContaining('Long-press table to drag smoothly'), findsOneWidget);
      expect(find.text('3 tables'), findsOneWidget);
    });

    testWidgets('tapping table shows selected table header with Shape dropdown popup and large + / - controls', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: FloorPlanEditorScreen(initialFloorId: 1),
        ),
      );
      await tester.pumpAndSettle();

      // Initially no table selected and no header + / - or shape dropdown
      expect(find.text('Table: —'), findsOneWidget);
      expect(find.byKey(const Key('table_shape_dropdown')), findsNothing);
      expect(find.byKey(const Key('table_resize_plus_101')), findsNothing);
      expect(find.byKey(const Key('table_resize_minus_101')), findsNothing);

      // Tap table T-01
      await tester.tap(find.text('T-01'));
      await tester.pumpAndSettle();

      // Header displays T-01, Shape dropdown popup, and + / - OUTSIDE the table card
      expect(find.text('T-01'), findsNWidgets(2));
      expect(find.byKey(const Key('table_shape_dropdown')), findsOneWidget);
      expect(find.byKey(const Key('table_resize_plus_101')), findsOneWidget);
      expect(find.byKey(const Key('table_resize_minus_101')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AnimatedPositioned),
          matching: find.byIcon(Icons.add_rounded),
        ),
        findsNothing,
      );

      // Select Circle from Shape dropdown popup
      await tester.tap(find.byKey(const Key('table_shape_dropdown')));
      await tester.pumpAndSettle();
      expect(find.text('Rectangle'), findsOneWidget);
      expect(find.text('Circle'), findsOneWidget);
      await tester.tap(find.text('Circle').last);
      await tester.pumpAndSettle();

      final tableContainer = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.ancestor(
            of: find.text('T-01').last,
            matching: find.byType(AnimatedPositioned),
          ),
          matching: find.byType(AnimatedContainer),
        ),
      );
      expect((tableContainer.decoration as BoxDecoration).shape, BoxShape.circle);
    });

    testWidgets('Grid Snap toggle switches between ON and OFF', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: FloorPlanEditorScreen(initialFloorId: 1),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Grid Snap: ON'), findsOneWidget);

      // Tap Grid Snap toggle
      await tester.tap(find.text('Grid Snap: ON'));
      await tester.pumpAndSettle();

      expect(find.text('Grid Snap: OFF'), findsOneWidget);

      // Tap again to turn back ON
      await tester.tap(find.text('Grid Snap: OFF'));
      await tester.pumpAndSettle();

      expect(find.text('Grid Snap: ON'), findsOneWidget);
    });

    testWidgets('Back button pops the screen', (tester) async {
      bool popped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  final res = await Navigator.of(ctx).push(
                    MaterialPageRoute(builder: (_) => const FloorPlanEditorScreen(initialFloorId: 1)),
                  );
                  if (res == false || res == null) popped = true;
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      // Open editor
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Floor Plan Editor'), findsOneWidget);

      // Click Back to Settings
      await tester.tap(find.text('Back to Settings'));
      await tester.pumpAndSettle();

      expect(popped, isTrue);
      expect(find.text('Open'), findsOneWidget);
    });

    testWidgets('long-press activates movable mode and smoothly drags table across the grid', (tester) async {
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

      expect(find.text('✋ Movable'), findsNothing);

      final table01Finder = find.descendant(
        of: find.byType(AnimatedPositioned),
        matching: find.text('T-01'),
      );
      final positionedFinder = find.ancestor(
        of: table01Finder,
        matching: find.byType(AnimatedPositioned),
      );
      final before = tester.widget<AnimatedPositioned>(positionedFinder);
      final startX = before.left ?? 0;
      final startY = before.top ?? 0;

      // Long-press and drag table T-01 across the grid
      final center = tester.getCenter(table01Finder);
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('✋ Movable'), findsOneWidget);

      await gesture.moveBy(const Offset(100, 60));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();

      final after = tester.widget<AnimatedPositioned>(positionedFinder);
      expect((after.left ?? 0), greaterThan(startX + 40));
      expect((after.top ?? 0), greaterThan(startY + 20));
    });

    testWidgets('tapping table displays large + / - buttons in header only; +/- resizes without moving position', (tester) async {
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

      // Initially no resize buttons visible anywhere
      expect(find.byKey(const Key('table_resize_plus_101')), findsNothing);
      expect(find.byKey(const Key('table_resize_minus_101')), findsNothing);

      // Tap table T-01 on canvas
      final table01Card = find.descendant(of: find.byType(AnimatedPositioned), matching: find.text('T-01'));
      final positioned01 = find.ancestor(of: table01Card, matching: find.byType(AnimatedPositioned));
      final initialPos = tester.widget<AnimatedPositioned>(positioned01);
      await tester.tap(table01Card);
      await tester.pumpAndSettle();

      // Touchscreen-sized + and - buttons appear in the header (not inside table body)
      final plusBtn = find.byKey(const Key('table_resize_plus_101'));
      final minusBtn = find.byKey(const Key('table_resize_minus_101'));
      expect(plusBtn, findsOneWidget);
      expect(minusBtn, findsOneWidget);
      expect(tester.getSize(plusBtn).width, greaterThanOrEqualTo(40));
      expect(tester.getSize(plusBtn).height, greaterThanOrEqualTo(36));
      expect(find.descendant(of: positioned01, matching: plusBtn), findsNothing);

      // Click + button to increase size (+20px) cleanly without moving left/top
      await tester.tap(plusBtn);
      await tester.pumpAndSettle();
      final afterPlus = tester.widget<AnimatedPositioned>(positioned01);
      expect(afterPlus.width, closeTo((initialPos.width ?? 0) * 1.2, 1.5));
      expect(afterPlus.height, closeTo((initialPos.height ?? 0) * 1.2, 1.5));
      expect(afterPlus.left, closeTo(initialPos.left ?? 0, 0.1));
      expect(afterPlus.top, closeTo(initialPos.top ?? 0, 0.1));

      // Click - button twice (120 -> 100 -> 80) without altering position
      await tester.tap(minusBtn);
      await tester.pumpAndSettle();
      await tester.tap(minusBtn);
      await tester.pumpAndSettle();
      final afterMinus = tester.widget<AnimatedPositioned>(positioned01);
      expect(afterMinus.width, closeTo((initialPos.width ?? 0) * 0.8, 1.5));
      expect(afterMinus.left, closeTo(initialPos.left ?? 0, 0.1));
      expect(afterMinus.top, closeTo(initialPos.top ?? 0, 0.1));
    });

    testWidgets('green swipe controls are completely removed', (tester) async {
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

      // No green arrow button or green resize handle exists
      expect(find.byKey(const Key('green_expand_btn_101')), findsNothing);
      expect(find.byKey(const Key('green_resize_handle_101')), findsNothing);
      expect(find.byTooltip('Expand table'), findsNothing);
    });

    testWidgets('directional buttons move 1 grid block on tap and smoothly advance 2 blocks/sec on hold then snap on release', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1200, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: FloorPlanEditorScreen(initialFloorId: 1),
        ),
      );
      await tester.pumpAndSettle();

      // Select T-01 (initial logical position 50, 50; viewport width 1200 = canvasWidth 1200 -> scale 1.0)
      final table01Card = find.descendant(of: find.byType(AnimatedPositioned), matching: find.text('T-01'));
      final positioned01 = find.ancestor(of: table01Card, matching: find.byType(AnimatedPositioned));
      await tester.tap(table01Card);
      await tester.pumpAndSettle();

      // Single tap Bottom -> moves down by 1 grid block (+20px -> top: 70), NOT to bottom!
      await tester.tap(find.byKey(const Key('move_bottom_btn')));
      await tester.pumpAndSettle();
      var pos = tester.widget<AnimatedPositioned>(positioned01);
      expect(pos.left, closeTo(50.0, 0.5));
      expect(pos.top, closeTo(70.0, 0.5));

      // Single tap Right -> moves right by 1 grid block (+20px -> left: 70)
      await tester.tap(find.byKey(const Key('move_right_btn')));
      await tester.pumpAndSettle();
      pos = tester.widget<AnimatedPositioned>(positioned01);
      expect(pos.left, closeTo(70.0, 0.5));
      expect(pos.top, closeTo(70.0, 0.5));

      // Single tap Top -> moves up by 1 grid block (-20px -> top: 50)
      await tester.tap(find.byKey(const Key('move_top_btn')));
      await tester.pumpAndSettle();
      pos = tester.widget<AnimatedPositioned>(positioned01);
      expect(pos.top, closeTo(50.0, 0.5));

      // Single tap Left -> moves left by 1 grid block (-20px -> left: 50)
      await tester.tap(find.byKey(const Key('move_left_btn')));
      await tester.pumpAndSettle();
      pos = tester.widget<AnimatedPositioned>(positioned01);
      expect(pos.left, closeTo(50.0, 0.5));

      // Long-press hold Right for 1.0s -> smooth ~2 grid blocks/sec (40px/s -> ~90) -> release snaps to grid (80 or 100)!
      final rightCenter = tester.getCenter(find.byKey(const Key('move_right_btn')));
      final hold = await tester.startGesture(rightCenter);
      await tester.pump(const Duration(milliseconds: 600)); // trigger longPressStart
      for (int i = 0; i < 62; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final midPos = tester.widget<AnimatedPositioned>(positioned01);
      // Should advance smoothly roughly 2 blocks (~40px from 50 -> ~90), never jumping straight to edge!
      expect(midPos.left, inInclusiveRange(80.0, 100.0));

      // Release -> immediately stops and snaps cleanly to valid 20px grid block
      await hold.up();
      await tester.pumpAndSettle();
      final snappedPos = tester.widget<AnimatedPositioned>(positioned01);
      expect((snappedPos.left ?? 0) % 20.0, closeTo(0.0, 0.01));
      expect(snappedPos.left, inInclusiveRange(80.0, 100.0));
    });

    testWidgets('canvas fits full screen width with vertical-only scroll and Auto Arrange works cleanly', (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1024, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: FloorPlanEditorScreen(initialFloorId: 1),
        ),
      );
      await tester.pumpAndSettle();

      // No InteractiveViewer and no horizontal Zoom buttons on canvas
      expect(find.byType(InteractiveViewer), findsNothing);
      expect(find.text('+ Zoom'), findsNothing);
      expect(find.text('- Zoom'), findsNothing);
      expect(find.text('Reset View'), findsNothing);

      // Canvas uses vertical-only SingleChildScrollView matching full available width
      final scrollFinder = find.byKey(const Key('floor_plan_editor_vertical_scroll'));
      expect(scrollFinder, findsOneWidget);
      final scrollWidget = tester.widget<SingleChildScrollView>(scrollFinder);
      expect(scrollWidget.scrollDirection, Axis.vertical);
      final scrollBox = tester.getSize(scrollFinder);
      expect(scrollBox.width, closeTo(1024.0, 1.0));

      // All tables remain within viewport width (zero horizontal overflow)
      for (final name in ['T-01', 'T-02', 'T-03']) {
        final rect = tester.getRect(find.descendant(of: find.byType(AnimatedPositioned), matching: find.text(name)));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(1024.0));
      }

      // Tap Auto Arrange
      await tester.tap(find.text('Auto Arrange'));
      await tester.pumpAndSettle();
      expect(find.text('Tables auto-arranged in a neat grid.'), findsOneWidget);
    });
  });
}
