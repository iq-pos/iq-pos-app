import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FloorModel & TableModel Floor Plan Geometries', () {
    test('FloorModel parses canvas dimensions correctly with fallback defaults', () {
      final jsonWithCanvas = {
        'id': 5,
        'name': '1st Floor',
        'table_count': 20,
        'canvas_width': 1400,
        'canvas_height': 900,
      };

      final floor = FloorModel.fromJson(jsonWithCanvas);
      expect(floor.id, 5);
      expect(floor.name, '1st Floor');
      expect(floor.canvasWidth, 1400);
      expect(floor.canvasHeight, 900);

      final outJson = floor.toJson();
      expect(outJson['canvas_width'], 1400);
      expect(outJson['canvas_height'], 900);

      // Default fallback
      final jsonWithoutCanvas = {
        'id': 6,
        'name': '2nd Floor',
      };
      final defaultFloor = FloorModel.fromJson(jsonWithoutCanvas);
      expect(defaultFloor.canvasWidth, 1200);
      expect(defaultFloor.canvasHeight, 800);
    });

    test('TableModel parses shape, position and dimensions with defaults', () {
      final jsonSquare = {
        'id': 101,
        'floor_id': 5,
        'table_name': 'Table 1',
        'shape': 'Square',
        'position_x': 50.0,
        'position_y': 80.0,
        'width': 100.0,
        'height': 100.0,
        'status': 'Available',
      };

      final tableSquare = TableModel.fromJson(jsonSquare);
      expect(tableSquare.id, 101);
      expect(tableSquare.floorId, 5);
      expect(tableSquare.shape, 'Square');
      expect(tableSquare.positionX, 50.0);
      expect(tableSquare.positionY, 80.0);
      expect(tableSquare.width, 100.0);
      expect(tableSquare.height, 100.0);

      final outJson = tableSquare.toJson();
      expect(outJson['shape'], 'Square');
      expect(outJson['position_x'], 50.0);
      expect(outJson['position_y'], 80.0);
      expect(outJson['width'], 100.0);
      expect(outJson['height'], 100.0);
    });

    test('TableModel rectangle shape defaults to 140x90 when dimensions omitted', () {
      final jsonRect = {
        'id': 102,
        'floor_id': 5,
        'table_name': 'Table 2',
        'shape': 'Rectangle',
        'status': 'Reserved',
      };

      final tableRect = TableModel.fromJson(jsonRect);
      expect(tableRect.shape, 'Rectangle');
      expect(tableRect.width, 140.0);
      expect(tableRect.height, 90.0);
      expect(tableRect.positionX, 0.0);
      expect(tableRect.positionY, 0.0);
    });

    test('TableModel circle shape parses correctly', () {
      final jsonCircle = {
        'id': 103,
        'floor_id': 5,
        'table_name': 'Table 3',
        'shape': 'Circle',
        'position_x': 200.0,
        'position_y': 150.0,
        'width': 120.0,
        'height': 120.0,
      };

      final tableCircle = TableModel.fromJson(jsonCircle);
      expect(tableCircle.shape, 'Circle');
      expect(tableCircle.positionX, 200.0);
      expect(tableCircle.positionY, 150.0);
      expect(tableCircle.width, 120.0);
      expect(tableCircle.height, 120.0);
    });

    test('TableModel copyWith preserves geometries', () {
      final original = TableModel(
        id: 1,
        floorId: 5,
        tableName: 'T-1',
        shape: 'Circle',
        positionX: 75.0,
        positionY: 120.0,
        width: 110.0,
        height: 110.0,
      );

      final copied = original.copyWith(status: 'Reserved');
      expect(copied.id, 1);
      expect(copied.status, 'Reserved');
      expect(copied.shape, 'Circle');
      expect(copied.positionX, 75.0);
      expect(copied.positionY, 120.0);
      expect(copied.width, 110.0);
      expect(copied.height, 110.0);
    });
  });

  group('FloorPlanState In-Memory Storage', () {
    test('applySyncedFloorPlan stores floor plan layout in memory without network calls', () async {
      final state = FloorPlanState.instance;

      final floors = [
        FloorModel(id: 10, name: 'Ground Floor', canvasWidth: 1200, canvasHeight: 800),
        FloorModel(id: 20, name: 'Rooftop', canvasWidth: 1400, canvasHeight: 900),
      ];

      final tables = [
        TableModel(
          id: 201,
          floorId: 10,
          tableName: 'G-1',
          shape: 'Square',
          positionX: 40.0,
          positionY: 60.0,
          width: 100.0,
          height: 100.0,
        ),
        TableModel(
          id: 202,
          floorId: 10,
          tableName: 'G-2',
          shape: 'Rectangle',
          positionX: 180.0,
          positionY: 60.0,
          width: 140.0,
          height: 90.0,
        ),
        TableModel(
          id: 203,
          floorId: 20,
          tableName: 'R-1',
          shape: 'Circle',
          positionX: 100.0,
          positionY: 100.0,
          width: 120.0,
          height: 120.0,
        ),
      ];

      await state.applySyncedFloorPlan(
        floors: floors,
        tables: tables,
        syncedAt: DateTime.now(),
      );

      expect(state.isReady, isTrue);
      expect(state.floors.length, 2);
      expect(state.tables.length, 3);

      final groundTables = state.tablesForFloor(10);
      expect(groundTables.length, 2);
      expect(groundTables[0].tableName, 'G-1');
      expect(groundTables[0].shape, 'Square');
      expect(groundTables[0].positionX, 40.0);
      expect(groundTables[1].tableName, 'G-2');
      expect(groundTables[1].shape, 'Rectangle');

      final rooftopTables = state.tablesForFloor(20);
      expect(rooftopTables.length, 1);
      expect(rooftopTables[0].tableName, 'R-1');
      expect(rooftopTables[0].shape, 'Circle');
    });

    test('20 tables layout maintains distinct coordinates and shapes', () async {
      final state = FloorPlanState.instance;
      final floors = [FloorModel(id: 5, name: '1st Floor')];
      final tables = List.generate(20, (i) {
        final id = i + 1;
        final shape = i % 3 == 0 ? 'Square' : (i % 3 == 1 ? 'Rectangle' : 'Circle');
        return TableModel(
          id: id,
          floorId: 5,
          tableName: 'Table $id',
          shape: shape,
          positionX: 50.0 + (i % 5) * 150.0,
          positionY: 40.0 + (i ~/ 5) * 120.0,
          width: shape == 'Rectangle' ? 140.0 : 100.0,
          height: shape == 'Rectangle' ? 90.0 : 100.0,
        );
      });

      await state.applySyncedFloorPlan(
        floors: floors,
        tables: tables,
        syncedAt: DateTime.now(),
      );

      final floor5Tables = state.tablesForFloor(5);
      expect(floor5Tables.length, 20);

      // Verify Table 1 and Table 20 positions and dimensions
      expect(floor5Tables[0].tableName, 'Table 1');
      expect(floor5Tables[0].positionX, 50.0);
      expect(floor5Tables[0].positionY, 40.0);
      expect(floor5Tables[0].shape, 'Square');

      expect(floor5Tables[19].tableName, 'Table 20');
      expect(floor5Tables[19].positionX, 50.0 + 4 * 150.0);
      expect(floor5Tables[19].positionY, 40.0 + 3 * 120.0);
      expect(floor5Tables[19].shape, 'Rectangle');

      // Verify no two tables share the exact same coordinates
      final coordinatePairs = floor5Tables.map((t) => '${t.positionX},${t.positionY}').toSet();
      expect(coordinatePairs.length, 20);
    });

    test('fallback grid calculation prevents overlapping when coordinates are 0.0', () {
      final tables = List.generate(20, (i) {
        final id = i + 1;
        return TableModel(
          id: id,
          floorId: 5,
          tableName: 'Table $id',
          shape: 'Square',
          positionX: 0.0,
          positionY: 0.0,
        );
      });

      final allAtZero = tables.length > 1 && tables.every((t) => t.positionX == 0.0 && t.positionY == 0.0);
      expect(allAtZero, isTrue);

      // Apply the fallback positioning logic used in DineInScreen & SettingsScreen
      final calculatedPositions = <String>[];
      for (var i = 0; i < tables.length; i++) {
        final table = tables[i];
        double left = table.positionX;
        double top = table.positionY;
        if (allAtZero || (left == 0.0 && top == 0.0 && i > 0)) {
          final col = i % 5;
          final row = i ~/ 5;
          final w = table.width > 0 ? table.width : 100.0;
          final h = table.height > 0 ? table.height : 100.0;
          left = 40.0 + col * (w + 30.0);
          top = 40.0 + row * (h + 30.0);
        }
        calculatedPositions.add('$left,$top');
      }

      // Ensure all 20 tables receive distinct non-overlapping positions
      expect(calculatedPositions.toSet().length, 20);
      // Table 1 is at 40, 40
      expect(calculatedPositions[0], '40.0,40.0');
      // Table 20 is at col 4, row 3 -> 40 + 4 * 130 = 560, 40 + 3 * 130 = 430
      expect(calculatedPositions[19], '560.0,430.0');
    });
  });

  group('Floor Plan Display Mode (Fixed vs Movable)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      SettingsService.setMockSqliteDb(null);
    });

    test('getFloorPlanMode defaults to fixed mode', () async {
      final mode = await SettingsService.instance.getFloorPlanMode();
      expect(mode, SettingsService.kFloorPlanModeFixed);
    });

    test('setFloorPlanMode updates mode to movable and persists', () async {
      final ok = await SettingsService.instance.setFloorPlanMode(SettingsService.kFloorPlanModeMovable);
      expect(ok, isTrue);

      final mode = await SettingsService.instance.getFloorPlanMode();
      expect(mode, SettingsService.kFloorPlanModeMovable);
    });

    test('setFloorPlanMode rejects invalid modes', () async {
      final ok = await SettingsService.instance.setFloorPlanMode('invalid_mode');
      expect(ok, isFalse);
    });

    test('setFloorPlanMode switches back to fixed mode', () async {
      await SettingsService.instance.setFloorPlanMode(SettingsService.kFloorPlanModeMovable);
      expect(await SettingsService.instance.getFloorPlanMode(), SettingsService.kFloorPlanModeMovable);

      await SettingsService.instance.setFloorPlanMode(SettingsService.kFloorPlanModeFixed);
      expect(await SettingsService.instance.getFloorPlanMode(), SettingsService.kFloorPlanModeFixed);
    });
  });

  group('Dine-In Table View Preference (Grid vs Floor Plan)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      SettingsService.setMockSqliteDb(null);
    });

    test('getDineInTableView defaults to grid view', () async {
      final view = await SettingsService.instance.getDineInTableView();
      expect(view, SettingsService.kDineInViewGrid);
    });

    test('setDineInTableView updates view to floor_plan and persists in SharedPreferences', () async {
      final ok = await SettingsService.instance.setDineInTableView(SettingsService.kDineInViewFloorPlan);
      expect(ok, isTrue);

      final view = await SettingsService.instance.getDineInTableView();
      expect(view, SettingsService.kDineInViewFloorPlan);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SettingsService.prefDineInTableViewKey), SettingsService.kDineInViewFloorPlan);
    });

    test('setDineInTableView rejects invalid view values', () async {
      final ok = await SettingsService.instance.setDineInTableView('invalid_view');
      expect(ok, isFalse);
    });

    test('setDineInTableView switches back to grid view and updates SharedPreferences', () async {
      await SettingsService.instance.setDineInTableView(SettingsService.kDineInViewFloorPlan);
      expect(await SettingsService.instance.getDineInTableView(), SettingsService.kDineInViewFloorPlan);

      await SettingsService.instance.setDineInTableView(SettingsService.kDineInViewGrid);
      expect(await SettingsService.instance.getDineInTableView(), SettingsService.kDineInViewGrid);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(SettingsService.prefDineInTableViewKey), SettingsService.kDineInViewGrid);
    });
  });
}

