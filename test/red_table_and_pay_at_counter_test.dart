import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TableModel Red Paid state mutual exclusivity', () {
    test('Available / Reserved / Completed (Paid) / Occupied are distinct', () {
      final avail = TableModel(
        id: 1,
        floorId: 1,
        tableName: 'T1',
        status: 'Available',
        hasActiveOrder: false,
      );
      expect(avail.isAvailable, isTrue);
      expect(avail.isReserved, isFalse);
      expect(avail.isPaymentCompleted, isFalse);
      expect(avail.isInKitchen, isFalse);

      final reserved = TableModel(
        id: 2,
        floorId: 1,
        tableName: 'T2',
        status: 'Reserved',
        hasActiveOrder: false,
      );
      expect(reserved.isAvailable, isFalse);
      expect(reserved.isReserved, isTrue);
      expect(reserved.isPaymentCompleted, isFalse);
      expect(reserved.isInKitchen, isFalse);

      final paid = TableModel(
        id: 3,
        floorId: 1,
        tableName: 'T3',
        status: 'Completed',
        hasActiveOrder: false,
      );
      expect(paid.isAvailable, isFalse);
      expect(paid.isReserved, isFalse);
      expect(paid.isPaymentCompleted, isTrue);
      expect(paid.isInKitchen, isFalse);

      final occupied = TableModel(
        id: 4,
        floorId: 1,
        tableName: 'T4',
        status: 'Reserved',
        hasActiveOrder: true,
        activeOrderId: 99,
      );
      expect(occupied.isAvailable, isFalse);
      expect(occupied.isReserved, isFalse);
      expect(occupied.isPaymentCompleted, isFalse);
      expect(occupied.isInKitchen, isTrue);
    });
  });

  group('FloorPlanState Completed (Red Paid) and Close Table transitions', () {
    setUp(() async {
      OrderSqlite.instance.skipDbOpenForTest = true;
      FloorTableRepository.instance.cache = InMemoryFloorTableCache();
      await FloorPlanState.instance.resetForTests();
      final seedFloor = FloorModel(id: 1, name: 'Main', tableCount: 1);
      final seedTable = TableModel(
        id: 10,
        floorId: 1,
        floorName: 'Main',
        tableName: 'Table 10',
        status: 'Reserved',
        hasActiveOrder: true,
        activeOrderId: 500,
        activeOrderNumber: 'ORD-500',
        businessId: 'B1',
      );
      await FloorTableRepository.instance.saveFloorPlanLocally(
        businessId: 'B1',
        floors: [seedFloor],
        tables: [seedTable],
      );
      FloorPlanState.instance.resolveBusinessId = () async => 'B1';
      await FloorPlanState.instance.ensureLoaded();
    });

    test('onTablePaymentCompleted sets Completed/Paid, onTableReleased resets Available', () async {
      await FloorPlanState.instance.onTablePaymentCompleted(tableId: 10);
      final paid = FloorPlanState.instance.tableById(10)!;
      expect(paid.status, 'Completed');
      expect(paid.isPaymentCompleted, isTrue);
      expect(paid.hasActiveOrder, isFalse);
      expect(paid.activeOrderId, isNull);

      await FloorPlanState.instance.onTableReleased(tableId: 10);
      final avail = FloorPlanState.instance.tableById(10)!;
      expect(avail.status, 'Available');
      expect(avail.isAvailable, isTrue);
      expect(avail.hasActiveOrder, isFalse);
    });

    test('live order Completed sets table Red Paid; Cancelled sets Available', () async {
      await FloorPlanState.instance.handleLiveOrderEvent(
        OrderEvent(
          orderId: 500,
          orderNumber: 'ORD-500',
          terminalId: 1,
          terminalName: 'POS',
          terminalType: 'Primary',
          orderStatus: 'Completed',
          orderType: 'DineIn',
          tableId: 10,
          tableName: 'Table 10',
          customerName: null,
          username: 'Admin',
          itemCount: 1,
          grandTotal: 100,
          receivedAt: DateTime.now(),
          businessId: 'B1',
        ),
      );
      expect(FloorPlanState.instance.tableById(10)!.isPaymentCompleted, isTrue);

      await FloorPlanState.instance.handleLiveOrderEvent(
        OrderEvent(
          orderId: 501,
          orderNumber: 'ORD-501',
          terminalId: 1,
          terminalName: 'POS',
          terminalType: 'Primary',
          orderStatus: 'Cancelled',
          orderType: 'DineIn',
          tableId: 10,
          tableName: 'Table 10',
          customerName: null,
          username: 'Admin',
          itemCount: 1,
          grandTotal: 100,
          receivedAt: DateTime.now(),
          businessId: 'B1',
        ),
      );
      expect(FloorPlanState.instance.tableById(10)!.isAvailable, isTrue);
    });
  });
}
