import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/printing/inbuilt_printer.dart';
import 'package:flutter_frontend/printing/printer_job_queue.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/screens/sales_history_screen.dart';
import 'package:flutter_frontend/screens/smart_ordering_screen.dart';
import 'package:flutter_frontend/services/barcode_scanner_service.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/state/stock_store.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/dine_in_kitchen_auto_print.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/kitchen_auto_print.dart';
import 'package:flutter_frontend/services/notification_center.dart';
import 'package:flutter_frontend/services/notification_sound.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/quick_sale_kitchen_auto_print.dart';
import 'package:flutter_frontend/services/receipt_auto_print.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

const _primaryTerminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'Main POS',
  terminalCode: 'POS-01',
  terminalType: TerminalModel.typePrimary,
  status: 'Active',
  printReceipt: true,
);

const _testUser = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Bistro',
  username: 'cashier1',
  email: 'cashier@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Admin',
);

http.Response _json(Map<String, dynamic> body, {int statusCode = 200}) =>
    http.Response(
      jsonEncode(body),
      statusCode,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

Map<String, dynamic> _lanPrinterRow({
  int id = 1,
  String name = 'Kitchen & Counter LAN',
  String ip = '192.168.1.50',
  int port = 9100,
  bool order = true,
  bool kitchen = true,
}) =>
    {
      'id': id,
      'printer_name': name,
      'connection_type': 'lan',
      'ip_address': ip,
      'port': port,
      'paper_size': 'mm80',
      'is_default': 1,
      'is_enabled': 1,
      'order_receipt_enabled': order ? 1 : 0,
      'kitchen_receipt_enabled': kitchen ? 1 : 0,
      'print_reports': 1,
    };

OrderEvent _orderEvent({
  String? businessId = '100',
  required int orderId,
  required String orderNumber,
  int? terminalId = 2,
  String terminalName = 'Sub Terminal',
  String terminalType = 'Sub',
  String? orderSource,
  required String orderType,
  required String orderStatus,
  bool printReceipt = false,
  int? tableId,
  String? tableName,
  String? customerName = 'Walk-in',
  String? username = 'staff',
  int itemCount = 1,
  double grandTotal = 100.0,
}) {
  return OrderEvent(
    businessId: businessId,
    orderId: orderId,
    orderNumber: orderNumber,
    terminalId: terminalId,
    terminalName: terminalName,
    terminalType: terminalType,
    orderSource: orderSource,
    orderType: orderType,
    orderStatus: orderStatus,
    printReceipt: printReceipt,
    tableId: tableId,
    tableName: tableName,
    customerName: customerName,
    username: username,
    itemCount: itemCount,
    grandTotal: grandTotal,
    receivedAt: DateTime.now(),
  );
}

ReceiptData _sampleReceipt(String orderNumber) => ReceiptData(
      businessName: 'Test Bistro',
      paperSize: PaperSize.mm80,
      order: ReceiptOrder(
        orderNumber: orderNumber,
        status: 'Completed',
        subtotal: 200.0,
        discount: 0.0,
        taxAmount: 10.0,
        taxPercentage: 5.0,
        total: 210.0,
        paymentMethod: 'Cash',
        orderType: 'QuickSale',
        createdAt: DateTime(2026, 12, 4, 12, 0),
      ),
      items: const [
        ReceiptItem(
          cartItemId: 1,
          quantity: 1,
          name: 'Paneer Tikka',
          lineTotal: 200.0,
        ),
      ],
    );

class _FakeFloorRepo extends FloorTableRepository {
  _FakeFloorRepo() : super.forTesting();

  List<FloorModel> floors = [];
  List<TableModel> tables = [];
  int syncAllCount = 0;
  int syncStatusesCount = 0;

  @override
  Future<CachedFloorPlan> loadCached(String businessId) async {
    return CachedFloorPlan(
      floors: floors,
      tables: tables,
      syncedAt: DateTime.now(),
    );
  }

  @override
  Future<FloorPlanSyncResult> syncAll({required String businessId}) async {
    syncAllCount++;
    return FloorPlanSyncResult.success(
      floors: floors,
      tables: tables,
      syncedAt: DateTime.now(),
    );
  }

  @override
  Future<FloorPlanSyncResult> syncStatuses({required String businessId}) async {
    syncStatusesCount++;
    return FloorPlanSyncResult.success(
      floors: floors,
      tables: tables,
      syncedAt: DateTime.now(),
    );
  }

  @override
  Future<void> updateTableLocally({
    required String businessId,
    required int tableId,
    required String status,
    required bool hasActiveOrder,
    int? activeOrderId,
    String? activeOrderNumber,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }

  @override
  Future<void> upsertFloorsLocally(
      String businessId, List<FloorModel> floors) async {}

  @override
  Future<void> removeFloorLocally(String businessId, int floorId) async {}

  @override
  Future<void> upsertTablesLocally(
      String businessId, List<TableModel> tables) async {}

  @override
  Future<void> removeTableLocally(String businessId, int tableId) async {}

  @override
  Future<void> clearAll() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUpAll(() {
    for (final channelName in const [
      'xyz.luan/audioplayers.global',
      'xyz.luan/audioplayers',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              MethodChannel(channelName), (_) async => null);
    }
  });

  setUp(() async {
    OrderSqlite.instance.skipDbOpenForTest = true;
    await OrderSqlite.instance.clear();
    SettingsService.setMockSqliteDb(null);
    PrinterSqlite.useInMemoryOnlyForTests = true;
    await PrinterSqlite.instance.resetForTests();
    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    FloorPlanState.instance.repository = FloorTableRepository.instance;
    ProductRepository.instance.cache = InMemoryProductCache();
    InbuiltPrinterManager.instance.resetForTesting();
    PrinterService.instance.resetMigrationCache();
    PrinterService.instance.resetPrinterGroupsCache();
    PrinterService.instance.sendReceiptOverride = null;
    PrinterService.reportPrintDispatcherOverride = null;

    ReceiptAutoPrint.instance.stop();
    ReceiptAutoPrint.instance.clearPrintedHistory();
    await KitchenAutoPrint.instance.stop();
    await NotificationCenter.instance.stop();
    NotificationCenter.instance.clear();
    NotificationSound.instance.playOverride = null;
    await SocketService.instance.disconnect();
    SocketService.instance.skipConnectionForTest = true;

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _testUser.toJsonString(),
      AppConstants.prefTerminal: _primaryTerminal.toJsonString(),
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
      SettingsService.prefShowProductImagesKey: true,
      SettingsService.prefDineInTableViewKey: SettingsService.kDineInViewGrid,
      'printer_settings': jsonEncode([_lanPrinterRow()]),
      'printer_settings_next_id': 2,
      'printer_receipt_flags_migrated': true,
    });

    await TerminalService.instance.loadStoredTerminal();
    CashFloatService.instance.isOpen.value = true;
    CashFloatService.instance.currentShift.value = null;

    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: '100',
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleSmartOrdering: true,
        modulePrinters: true,
        updatedAt: DateTime.now(),
      ),
    );
  });

  tearDown(() async {
    await PrinterJobQueue.instance.drainAll();
    await KitchenAutoPrint.instance.stop();
    ReceiptAutoPrint.instance.stop();
    ReceiptAutoPrint.instance.clearPrintedHistory();
    await NotificationCenter.instance.stop();
    NotificationCenter.instance.clear();
    NotificationSound.instance.playOverride = null;
    await BarcodeScannerService.instance.stop();
    await SocketService.instance.disconnect();
    SocketService.instance.skipConnectionForTest = false;

    PrinterService.instance.sendReceiptOverride = null;
    PrinterService.reportPrintDispatcherOverride = null;
    InbuiltPrinterManager.instance.resetForTesting();
    await PrinterSqlite.instance.resetForTests();
    PrinterSqlite.useInMemoryOnlyForTests = false;

    OrderService.instance.client = http.Client();
    ProductService.instance.client = http.Client();
    CategoryService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    FloorTableService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
    PrinterService.instance.client = http.Client();

    await FloorPlanState.instance.resetForTests();
    await SettingsService.instance.drainTablePrefsQueue();
    await ProductCatalog.instance.resetForTests();
    StockStore.instance.resetForTests();
    CashFloatService.instance.cancelPendingRefreshForTest();
    BusinessModuleService.instance.resetToDefault();
    await TerminalService.instance.clearTerminal();
    SettingsService.setMockSqliteDb(null);
    OrderSqlite.instance.skipDbOpenForTest = false;
  });

  group('Test 1: Simultaneous 15 incoming orders (5 Sub-Terminals + 10 Smart Ordering)', () {
    test('processes, auto-prints, and stores notifications for all 15 simultaneous orders with zero drops', () async {
      final ordersById = <int, Map<String, dynamic>>{};
      final settledBatches = <int>[];
      final claimedQuickSales = <int>{};

      // 5 Sub-Terminal orders: 3 DineIn KitchenIn (101..103), 2 QuickSale Completed (104..105)
      for (var i = 101; i <= 103; i++) {
        ordersById[i] = {
          'id': i,
          'order_number': 'ORD-$i',
          'business_id': '100',
          'order_type': 'DineIn',
          'order_status': 'KitchenIn',
          'terminal_id': i - 90,
          'terminal_type': 'Sub',
          'table_id': i - 100,
          'table_name': 'T${i - 100}',
          'subtotal': 150.0,
          'discount_amount': 0.0,
          'tax_percentage': 5.0,
          'tax_amount': 7.5,
          'grand_total': 157.5,
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'items': [
            {
              'product_id': 1,
              'product_name': 'Paneer Tikka',
              'quantity': 1,
              'price': 150.0,
            }
          ],
          'kitchen_sent_items': [],
        };
      }
      for (var i = 104; i <= 105; i++) {
        ordersById[i] = {
          'id': i,
          'order_number': 'ORD-$i',
          'business_id': '100',
          'order_type': 'QuickSale',
          'order_status': 'Completed',
          'payment_method': 'Cash',
          'print_receipt': true,
          'terminal_id': i - 90,
          'terminal_type': 'Sub',
          'subtotal': 200.0,
          'discount_amount': 0.0,
          'tax_percentage': 5.0,
          'tax_amount': 10.0,
          'grand_total': 210.0,
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'items': [
            {
              'product_id': 2,
              'product_name': 'Masala Dosa',
              'quantity': 2,
              'price': 100.0,
            }
          ],
        };
      }

      // 10 Smart Ordering Pending orders (201..210)
      for (var i = 201; i <= 210; i++) {
        ordersById[i] = {
          'id': i,
          'order_number': 'ORD-$i',
          'business_id': '100',
          'order_type': 'QuickSale',
          'order_status': 'Pending',
          'order_source': 'SmartOrdering',
          'terminal_type': 'SmartOrdering',
          'subtotal': 100.0,
          'discount_amount': 0.0,
          'tax_percentage': 5.0,
          'tax_amount': 5.0,
          'grand_total': 105.0,
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'items': [
            {
              'product_id': 3,
              'product_name': 'Filter Coffee',
              'quantity': 1,
              'price': 100.0,
            }
          ],
        };
      }

      final client = MockClient((req) async {
        final path = req.url.path;
        final batchMatch =
            RegExp(r'/api/orders/(\d+)/kitchen-batch$').firstMatch(path);
        if (batchMatch != null && req.method == 'POST') {
          final id = int.parse(batchMatch.group(1)!);
          final order = ordersById[id]!;
          return _json({
            'claimed': true,
            'batch_id': id * 10,
            'first_send': true,
            'new_items': order['items'],
            'void_items': [],
          });
        }
        final settleMatch =
            RegExp(r'/api/orders/(\d+)/kitchen-batch/(\d+)/settle$')
                .firstMatch(path);
        if (settleMatch != null && req.method == 'POST') {
          settledBatches.add(int.parse(settleMatch.group(1)!));
          return _json({'success': true});
        }
        final claimPrintMatch =
            RegExp(r'/api/orders/(\d+)/kitchen-print$').firstMatch(path);
        if (claimPrintMatch != null && req.method == 'POST') {
          final id = int.parse(claimPrintMatch.group(1)!);
          final won = claimedQuickSales.add(id);
          return _json({'claimed': won});
        }
        final orderMatch = RegExp(r'/api/orders/(\d+)$').firstMatch(path);
        if (orderMatch != null && req.method == 'GET') {
          final id = int.parse(orderMatch.group(1)!);
          return _json({'success': true, 'order': ordersById[id]});
        }
        if (path == '/api/printer-groups') {
          return _json({'success': true, 'printer_groups': []});
        }
        if (path == '/api/orders' && req.method == 'GET') {
          return _json({'success': true, 'orders': []});
        }
        return _json({'success': true});
      });

      OrderService.instance.client = client;
      PrinterService.instance.client = client;

      final printedKitchenOrders = <String>[];
      final printedOrderReceipts = <String>[];
      var inFlightPrints = 0;
      var maxConcurrentPrints = 0;
      PrinterService.instance.sendReceiptOverride = (printer, data) async {
        inFlightPrints++;
        if (inFlightPrints > maxConcurrentPrints) {
          maxConcurrentPrints = inFlightPrints;
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
        final num = data.order.orderNumber ?? '';
        if (data.document == PrintDocument.kitchenTicket) {
          printedKitchenOrders.add(num);
        } else {
          printedOrderReceipts.add(num);
        }
        inFlightPrints--;
      };

      var soundEvents = 0;
      NotificationSound.instance.playOverride = () async {
        soundEvents++;
      };

      await SocketService.instance.connect();
      await NotificationCenter.instance.start();
      KitchenAutoPrint.instance.start();
      ReceiptAutoPrint.instance.start();

      // Dispatch all 15 incoming socket events simultaneously
      for (var i = 101; i <= 103; i++) {
        SocketService.instance.emitOrderCreatedForTest(
          _orderEvent(
            orderId: i,
            orderNumber: 'ORD-$i',
            terminalId: i - 90,
            terminalName: 'Sub ${i - 100}',
            terminalType: 'Sub',
            orderType: 'DineIn',
            orderStatus: 'KitchenIn',
            tableId: i - 100,
            tableName: 'T${i - 100}',
            grandTotal: 157.5,
          ),
        );
      }
      for (var i = 104; i <= 105; i++) {
        SocketService.instance.emitOrderCreatedForTest(
          _orderEvent(
            orderId: i,
            orderNumber: 'ORD-$i',
            terminalId: i - 90,
            terminalName: 'Sub ${i - 100}',
            terminalType: 'Sub',
            orderType: 'QuickSale',
            orderStatus: 'Completed',
            printReceipt: true,
            itemCount: 2,
            grandTotal: 210.0,
          ),
        );
      }
      for (var i = 201; i <= 210; i++) {
        SocketService.instance.emitOrderCreatedForTest(
          _orderEvent(
            orderId: i,
            orderNumber: 'ORD-$i',
            terminalId: null,
            terminalName: 'Smart Ordering',
            terminalType: 'SmartOrdering',
            orderSource: 'SmartOrdering',
            orderType: 'QuickSale',
            orderStatus: 'Pending',
            grandTotal: 105.0,
          ),
        );
      }

      // Allow all async claims + serialized print jobs to complete
      for (var tick = 0; tick < 30; tick++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await PrinterJobQueue.instance.drainAll();
        if (printedKitchenOrders.length >= 5 &&
            printedOrderReceipts.length >= 2 &&
            settledBatches.length >= 3) {
          break;
        }
      }

      // Zero concurrent overlap on the shared printer
      expect(maxConcurrentPrints, equals(1));
      expect(PrinterJobQueue.instance.activeQueueCount, equals(0));

      // All 3 Sub-Terminal Dine-In orders + 2 Sub-Terminal QuickSale orders got 1 kitchen ticket each
      expect(settledBatches.toSet(), equals({101, 102, 103}));
      expect(printedKitchenOrders.where((o) => o == 'ORD-101').length, equals(1));
      expect(printedKitchenOrders.where((o) => o == 'ORD-102').length, equals(1));
      expect(printedKitchenOrders.where((o) => o == 'ORD-103').length, equals(1));
      expect(printedKitchenOrders.where((o) => o == 'ORD-104').length, equals(1));
      expect(printedKitchenOrders.where((o) => o == 'ORD-105').length, equals(1));

      // Sub-Terminal Completed QuickSale orders (with printReceipt: true) got 1 customer receipt each
      expect(printedOrderReceipts.where((o) => o == 'ORD-104').length, equals(1));
      expect(printedOrderReceipts.where((o) => o == 'ORD-105').length, equals(1));

      // All 15 notifications preserved (NotificationCenter maxItems = 50)
      expect(NotificationCenter.instance.items.length, equals(15));
      expect(soundEvents, equals(15));
    });
  });

  group('Test 2: Global Printer Queue serialization, error isolation & unique temp filenames', () {
    test('serializes concurrent jobs on same printer (including manual + auto-print) in strict FIFO order and recovers from failures', () async {
      final executionOrder = <int>[];
      var inFlight = 0;
      var maxConcurrent = 0;

      const printerKey = 'lan:192.168.1.50:9100';

      Future<void> job(int index, {bool shouldFail = false, int delayMs = 8}) {
        return PrinterJobQueue.instance.enqueue(printerKey, () async {
          inFlight++;
          if (inFlight > maxConcurrent) maxConcurrent = inFlight;
          await Future<void>.delayed(Duration(milliseconds: delayMs));
          executionOrder.add(index);
          inFlight--;
          if (shouldFail) {
            throw StateError('Simulated printer write error for job $index');
          }
        });
      }

      final f0 = job(0, delayMs: 25); // slow first auto-print
      final f1 = job(1, shouldFail: true, delayMs: 5); // failing middle job
      final f2 = job(2, delayMs: 12); // cashier manual print
      final f3 = job(3, delayMs: 5); // fast auto-print

      await f0;
      await expectLater(f1, throwsStateError);
      await Future.wait([f2, f3]);

      expect(maxConcurrent, equals(1));
      expect(executionOrder, equals([0, 1, 2, 3]));
      expect(PrinterJobQueue.instance.activeQueueCount, equals(0));
    });

    test('runs jobs targeting different printers concurrently without cross-blocking', () async {
      final lanKey = PrinterJobQueue.lanTransportKey('192.168.1.50', 9100);
      final usbKey = PrinterJobQueue.usbTransportKey('EPSON_TM_T82');

      final bothStarted = Completer<void>();
      var startedCount = 0;

      Future<String> runOn(String key, String label) {
        return PrinterJobQueue.instance.enqueue(key, () async {
          startedCount++;
          if (startedCount == 2 && !bothStarted.isCompleted) {
            bothStarted.complete();
          }
          await bothStarted.future.timeout(const Duration(seconds: 2));
          return label;
        });
      }

      final results = await Future.wait([
        runOn(lanKey, 'LAN'),
        runOn(usbKey, 'USB'),
      ]);

      expect(results, equals(['LAN', 'USB']));
      expect(startedCount, equals(2));
      expect(PrinterJobQueue.instance.activeQueueCount, equals(0));
    });

    test('serializes InbuiltPrinterManager.printRawEscPos and PrinterService.sendReceiptToPrinter', () async {
      var inbuiltInFlight = 0;
      var inbuiltMax = 0;
      final inbuiltOrder = <String>[];

      InbuiltPrinterManager.instance.printRawOverride = (bytes, paper) async {
        inbuiltInFlight++;
        if (inbuiltInFlight > inbuiltMax) inbuiltMax = inbuiltInFlight;
        await Future<void>.delayed(const Duration(milliseconds: 10));
        inbuiltOrder.add(utf8.decode(bytes));
        inbuiltInFlight--;
      };

      await Future.wait([
        InbuiltPrinterManager.instance
            .printRawEscPos(Uint8List.fromList(utf8.encode('A'))),
        InbuiltPrinterManager.instance
            .printRawEscPos(Uint8List.fromList(utf8.encode('B'))),
        InbuiltPrinterManager.instance
            .printRawEscPos(Uint8List.fromList(utf8.encode('C'))),
      ]);

      expect(inbuiltMax, equals(1));
      expect(inbuiltOrder, equals(['A', 'B', 'C']));

      const printer = PrinterSettings(
        id: 1,
        printerName: 'Kitchen LAN',
        connectionType: 'lan',
        ipAddress: '192.168.1.50',
        port: 9100,
      );
      var extInFlight = 0;
      var extMax = 0;
      final extOrders = <String>[];
      PrinterService.instance.sendReceiptOverride = (_, receipt) async {
        extInFlight++;
        if (extInFlight > extMax) extMax = extInFlight;
        await Future<void>.delayed(const Duration(milliseconds: 8));
        extOrders.add(receipt.order.orderNumber ?? '');
        extInFlight--;
      };

      await Future.wait([
        PrinterService.instance
            .sendReceiptToPrinter(printer, _sampleReceipt('BG-1')),
        PrinterService.instance
            .sendReceiptToPrinter(printer, _sampleReceipt('MANUAL-2')),
        PrinterService.instance
            .sendReceiptToPrinter(printer, _sampleReceipt('BG-3')),
      ]);

      expect(extMax, equals(1));
      expect(extOrders, equals(['BG-1', 'MANUAL-2', 'BG-3']));
    });

    test('generates 500 collision-free temp file IDs concurrently', () async {
      final ids = await Future.wait(
        List.generate(
            500, (_) async => PrinterJobQueue.instance.nextUniqueTempId()),
      );
      expect(ids.toSet().length, equals(500));
    });
  });

  group('Test 3: Cashier QuickSale workflow & CashFloatService filtering', () {
    test('CashFloatService ignores Pending/KitchenIn bursts and debounces Completed/Refund bursts into 1 fetch', () async {
      var shiftFetchCount = 0;
      final client = MockClient((req) async {
        if (req.url.path.endsWith('/api/cash-float/current')) {
          shiftFetchCount++;
          return _json({
            'success': true,
            'isOpen': true,
            'shift': {
              'id': 1,
              'terminal_id': 1,
              'opening_float': 500.0,
              'status': 'open',
            },
          });
        }
        return _json({'success': true});
      });
      CashFloatService.instance.client = client;

      await SocketService.instance.connect();

      // Emit 15 non-cash Pending / KitchenIn socket events
      for (var i = 1; i <= 10; i++) {
        SocketService.instance.emitOrderCreatedForTest(
          _orderEvent(
            orderId: i,
            orderNumber: 'SO-$i',
            terminalId: null,
            terminalName: 'Smart Ordering',
            terminalType: 'SmartOrdering',
            orderSource: 'SmartOrdering',
            orderType: 'QuickSale',
            orderStatus: 'Pending',
          ),
        );
      }
      for (var i = 11; i <= 15; i++) {
        SocketService.instance.emitOrderCreatedForTest(
          _orderEvent(
            orderId: i,
            orderNumber: 'SUB-$i',
            terminalId: i,
            terminalType: 'Sub',
            orderType: 'DineIn',
            orderStatus: 'KitchenIn',
            tableId: i,
            tableName: 'T$i',
            itemCount: 2,
            grandTotal: 250.0,
          ),
        );
      }

      await Future<void>.delayed(const Duration(milliseconds: 450));
      expect(shiftFetchCount, equals(0));

      // Now burst 5 Completed/Refunded events rapidly; should coalesce into 1 API call
      for (var i = 20; i < 25; i++) {
        SocketService.instance.emitOrderChangedForTest(
          _orderEvent(
            orderId: i,
            orderNumber: 'COMP-$i',
            terminalId: 2,
            terminalType: 'Sub',
            orderType: 'QuickSale',
            orderStatus: i == 24 ? 'Refunded' : 'Completed',
            grandTotal: 120.0,
          ),
        );
      }

      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(shiftFetchCount, equals(1));
    });

    testWidgets('QuickSale cart state stays undisturbed while 15 concurrent incoming orders arrive', (tester) async {
      final productCache = InMemoryProductCache();
      ProductRepository.instance.cache = productCache;
      ProductCatalog.instance.resolveBusinessId = () async => '100';
      await ProductCatalog.instance.resetForTests();
      await productCache.replaceCatalog(
        businessId: '100',
        categories: [CategoryModel(id: 1, name: 'Mains')],
        products: [
          ProductModel(
            id: 1,
            name: 'Paneer Tikka',
            price: 100.0,
            categoryId: 1,
            categoryName: 'Mains',
          ),
        ],
        syncedAt: DateTime.now(),
      );
      await ProductCatalog.instance.ensureLoaded();

      final floorState = FloorPlanState.instance;
      FloorTableRepository.instance.cache = InMemoryFloorTableCache();
      floorState.repository = FloorTableRepository.instance;
      floorState.resolveBusinessId = () async => '100';
      await floorState.resetForTests();
      await floorState.ensureLoaded();

      final mockClient = MockClient((req) async {
        final path = req.url.path;
        if (path == '/api/settings') {
          return _json({
            'success': true,
            'settings': {
              'tax_percentage': '5.0',
              'product_grid_columns': 4,
              'show_product_images': true,
            },
          });
        }
        if (path == '/api/printer-groups') {
          return _json({'success': true, 'printer_groups': []});
        }
        if (path == '/api/orders' && req.method == 'GET') {
          return _json({'success': true, 'orders': []});
        }
        return _json({'success': true});
      });

      OrderService.instance.client = mockClient;
      ProductService.instance.client = mockClient;
      CategoryService.instance.client = mockClient;
      SettingsService.instance.client = mockClient;
      FloorTableService.instance.client = mockClient;
      CashFloatService.instance.client = mockClient;
      TerminalService.instance.client = mockClient;
      PrinterService.instance.client = mockClient;

      await SocketService.instance.connect();
      await NotificationCenter.instance.start();

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 950);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: QuickSaleScreen())),
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Add Paneer Tikka x2 to cashier's QuickSale cart
      await tester.tap(find.text('Paneer Tikka').first);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('Paneer Tikka').first);
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('₹210.00'), findsOneWidget);

      // Fire 15 concurrent socket orders while cashier has active items in cart
      for (var i = 301; i <= 315; i++) {
        SocketService.instance.emitOrderCreatedForTest(
          _orderEvent(
            orderId: i,
            orderNumber: 'LIVE-$i',
            terminalId: i <= 305 ? i - 290 : null,
            terminalName: i <= 305 ? 'Sub' : 'Smart Ordering',
            terminalType: i <= 305 ? 'Sub' : 'SmartOrdering',
            orderSource: i <= 305 ? null : 'SmartOrdering',
            orderType: i <= 305 ? 'DineIn' : 'QuickSale',
            orderStatus: i <= 305 ? 'KitchenIn' : 'Pending',
          ),
        );
      }

      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('₹210.00'), findsOneWidget);
      expect(find.text('Place Order'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Test 4: SalesHistoryScreen isolation from Socket.IO and MainScreen remounts', () {
    testWidgets('does not remount SalesHistoryScreen, refetch GET /api/orders, or reset active filter on live Socket.IO orders', (tester) async {
      var ordersListFetches = 0;
      final client = MockClient((req) async {
        final path = req.url.path;
        if (path.endsWith('/api/orders/stats')) {
          return _json({
            'success': true,
            'stats': {'all': 1, 'completed': 1, 'pending': 0, 'cancelled': 0},
          });
        }
        if (path.endsWith('/api/orders') && req.method == 'GET') {
          ordersListFetches++;
          return _json({
            'success': true,
            'orders': [
              {
                'id': 501,
                'order_number': 'ORD-700101',
                'order_type': 'QuickSale',
                'order_status': 'Completed',
                'refund_status': 'No Refund',
                'total_refunded_amount': 0.0,
                'payment_method': 'Cash',
                'created_at': '2026-12-01T10:00:00.000Z',
                'subtotal': 100.0,
                'discount_amount': 0.0,
                'tax_percentage': 5.0,
                'tax_amount': 5.0,
                'grand_total': 105.0,
                'items': [
                  {
                    'id': 1,
                    'product_name': 'Cold Coffee',
                    'quantity': 1,
                    'refunded_quantity': 0,
                    'price': 100.0,
                  }
                ],
              },
            ],
            'pagination': {'total': 1, 'page': 1, 'totalPages': 1},
          });
        }
        if (path == '/api/settings') {
          return _json({
            'success': true,
            'settings': {'tax_percentage': '5.0'},
          });
        }
        return _json({'success': true, 'printer_groups': []});
      });

      OrderService.instance.client = client;
      SettingsService.instance.client = client;
      CashFloatService.instance.client = client;
      TerminalService.instance.client = client;
      FloorTableService.instance.client = client;
      ProductService.instance.client = client;
      CategoryService.instance.client = client;
      PrinterService.instance.client = client;

      final productCache = InMemoryProductCache();
      ProductRepository.instance.cache = productCache;
      ProductCatalog.instance.resolveBusinessId = () async => '100';
      await ProductCatalog.instance.resetForTests();
      await productCache.replaceCatalog(
        businessId: '100',
        categories: const [],
        products: const [],
        syncedAt: DateTime.now(),
      );
      await ProductCatalog.instance.ensureLoaded();

      final floorRepo = _FakeFloorRepo();
      FloorPlanState.instance.repository = floorRepo;
      FloorPlanState.instance.resolveBusinessId = () async => '100';
      await FloorPlanState.instance.resetForTests();
      await FloorPlanState.instance.ensureLoaded();

      await SocketService.instance.connect();

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1600, 1000);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: MainScreen()));
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();

      // Open Settings dropdown in AppHeader and switch to Sales History inside MainScreen
      await tester.tap(find.text('Settings').first);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.tap(find.text('Sales History').last);
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      tester.takeException();

      expect(find.byType(SalesHistoryScreen), findsOneWidget);
      final initialState = tester.state(find.byType(SalesHistoryScreen));

      // Sales History displays only the Completed summary card
      expect(
        find.descendant(
          of: find.byType(SalesHistoryScreen),
          matching: find.text('Completed'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(SalesHistoryScreen),
          matching: find.text('All Orders'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(SalesHistoryScreen),
          matching: find.text('Pending'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byType(SalesHistoryScreen),
          matching: find.text('Canceled'),
        ),
        findsNothing,
      );
      final fetchesBeforeBurst = ordersListFetches;

      // Fire 15 simultaneous Socket.IO live orders while cashier views Sales History
      for (var i = 801; i <= 815; i++) {
        SocketService.instance.emitOrderCreatedForTest(
          _orderEvent(
            orderId: i,
            orderNumber: 'LIVE-$i',
            terminalId: 2,
            terminalType: 'Sub',
            orderType: 'QuickSale',
            orderStatus: 'Completed',
            grandTotal: 99.0,
          ),
        );
      }
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      // Same State instance preserved (no ValueKey remount in MainScreen)
      expect(
        identical(initialState, tester.state(find.byType(SalesHistoryScreen))),
        isTrue,
      );
      // Zero extra GET /api/orders calls triggered by Socket.IO
      expect(ordersListFetches, equals(fetchesBeforeBurst));
    });
  });

  group('Test 5: Same-order rapid updates (_pendingRecheck) & table concurrency', () {
    test('DineInKitchenAutoPrint queues follow-up recheck when update arrives while _inFlight', () async {
      final firstClaimGate = Completer<void>();
      var claimCallCount = 0;
      final printedBatches = <String>[];

      final client = MockClient((req) async {
        final path = req.url.path;
        if (path == '/api/orders/501/kitchen-batch' && req.method == 'POST') {
          claimCallCount++;
          if (claimCallCount == 1) {
            await firstClaimGate.future;
            return _json({
              'claimed': true,
              'batch_id': 1,
              'first_send': true,
              'new_items': [
                {
                  'product_id': 10,
                  'product_name': 'Burger',
                  'quantity': 1,
                  'price': 120.0,
                }
              ],
              'void_items': [],
            });
          }
          if (claimCallCount == 2) {
            return _json({
              'claimed': true,
              'batch_id': 2,
              'first_send': false,
              'new_items': [
                {
                  'product_id': 11,
                  'product_name': 'Fries',
                  'quantity': 1,
                  'price': 80.0,
                }
              ],
              'void_items': [],
            });
          }
          return _json({'claimed': false});
        }
        if (path.contains('/kitchen-batch/') && path.endsWith('/settle')) {
          return _json({'success': true});
        }
        if (path == '/api/orders/501' && req.method == 'GET') {
          return _json({
            'success': true,
            'order': {
              'id': 501,
              'order_number': 'ORD-501',
              'order_type': 'DineIn',
              'order_status': 'KitchenIn',
              'table_id': 5,
              'table_name': 'T5',
              'floor_name': 'Main',
              'pax': 2,
            },
          });
        }
        if (path == '/api/printer-groups') {
          return _json({'success': true, 'printer_groups': []});
        }
        return _json({'success': true});
      });

      OrderService.instance.client = client;
      PrinterService.instance.client = client;
      PrinterService.instance.sendReceiptOverride = (_, receipt) async {
        for (final item in receipt.items) {
          printedBatches.add(item.name);
        }
      };

      await SocketService.instance.connect();
      DineInKitchenAutoPrint.instance.start();

      // Update #1 starts processing and waits on firstClaimGate
      SocketService.instance.emitOrderChangedForTest(
        _orderEvent(
          orderId: 501,
          orderNumber: 'ORD-501',
          orderType: 'DineIn',
          orderStatus: 'KitchenIn',
          tableId: 5,
          tableName: 'T5',
          grandTotal: 120.0,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 25));

      // Update #2 for the SAME orderId 501 arrives while Update #1 is still in flight
      SocketService.instance.emitOrderChangedForTest(
        _orderEvent(
          orderId: 501,
          orderNumber: 'ORD-501',
          orderType: 'DineIn',
          orderStatus: 'KitchenIn',
          tableId: 5,
          tableName: 'T5',
          itemCount: 2,
          grandTotal: 200.0,
        ),
      );

      firstClaimGate.complete();

      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await PrinterJobQueue.instance.drainAll();
        if (claimCallCount >= 2 && printedBatches.length >= 2) break;
      }

      expect(claimCallCount, equals(2));
      expect(printedBatches, equals(['Burger', 'Fries']));
    });

    test('QuickSaleKitchenAutoPrint queues follow-up recheck when update arrives while _inFlight', () async {
      final firstFetchGate = Completer<void>();
      var fetchCount = 0;
      var claimCount = 0;

      final client = MockClient((req) async {
        final path = req.url.path;
        if (path == '/api/orders/601' && req.method == 'GET') {
          fetchCount++;
          if (fetchCount == 1) {
            await firstFetchGate.future;
            return _json({
              'success': true,
              'order': {
                'id': 601,
                'order_number': 'ORD-601',
                'order_type': 'QuickSale',
                'order_status': 'Pending',
              },
            });
          }
          return _json({
            'success': true,
            'order': {
              'id': 601,
              'order_number': 'ORD-601',
              'order_type': 'QuickSale',
              'order_status': 'KitchenIn',
              'subtotal': 100.0,
              'tax_percentage': 5.0,
              'tax_amount': 5.0,
              'grand_total': 105.0,
              'created_at': DateTime.now().toUtc().toIso8601String(),
              'items': [
                {
                  'product_id': 1,
                  'product_name': 'Wrap',
                  'quantity': 1,
                  'price': 100.0,
                }
              ],
            },
          });
        }
        if (path == '/api/orders/601/kitchen-print' && req.method == 'POST') {
          claimCount++;
          return _json({'claimed': claimCount == 1});
        }
        if (path == '/api/printer-groups') {
          return _json({'success': true, 'printer_groups': []});
        }
        return _json({'success': true});
      });

      OrderService.instance.client = client;
      PrinterService.instance.client = client;
      final printedOrders = <String>[];
      PrinterService.instance.sendReceiptOverride = (_, receipt) async {
        printedOrders.add(receipt.order.orderNumber ?? '');
      };

      await SocketService.instance.connect();
      QuickSaleKitchenAutoPrint.instance.start();

      SocketService.instance.emitOrderChangedForTest(
        _orderEvent(
          orderId: 601,
          orderNumber: 'ORD-601',
          orderType: 'QuickSale',
          orderStatus: 'KitchenIn',
          grandTotal: 105.0,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 25));

      SocketService.instance.emitOrderChangedForTest(
        _orderEvent(
          orderId: 601,
          orderNumber: 'ORD-601',
          orderType: 'QuickSale',
          orderStatus: 'KitchenIn',
          grandTotal: 105.0,
        ),
      );

      firstFetchGate.complete();

      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await PrinterJobQueue.instance.drainAll();
        if (fetchCount >= 2 && printedOrders.isNotEmpty) break;
      }

      expect(claimCount, equals(1));
      expect(fetchCount, greaterThanOrEqualTo(2));
      expect(printedOrders, equals(['ORD-601']));
    });

    test('serializes concurrent FloorPlanState and SettingsService local table updates without lost writes', () async {
      final repo = _FakeFloorRepo()
        ..floors = [FloorModel(id: 1, name: 'Main')]
        ..tables = [
          for (var id = 1; id <= 5; id++)
            TableModel(
              id: id,
              floorId: 1,
              floorName: 'Main',
              tableName: 'T$id',
              status: 'Available',
              hasActiveOrder: false,
            ),
        ];

      FloorPlanState.instance.repository = repo;
      FloorPlanState.instance.resolveBusinessId = () async => '100';
      await FloorPlanState.instance.resetForTests();
      await FloorPlanState.instance.ensureLoaded();

      // Interleaved rapid updates on the same table (id: 1)
      await Future.wait([
        FloorPlanState.instance.onTableOrderPlaced(
          tableId: 1,
          orderId: 50,
          orderNumber: 'ORD-50',
        ),
        FloorPlanState.instance.onTableReleased(tableId: 1),
        FloorPlanState.instance
            .onTableStatusChanged(tableId: 1, status: 'Reserved'),
      ]);

      final table1 = FloorPlanState.instance.tableById(1);
      expect(table1?.status, equals('Reserved'));

      // Concurrent SettingsService local table status writes across Tables 1..5
      await SettingsService.instance.saveLocalTables(repo.tables);
      await Future.wait([
        for (var id = 1; id <= 5; id++)
          SettingsService.instance.updateLocalTableStatus(
            tableId: id,
            status: 'Occupied',
            hasActiveOrder: true,
            activeOrderId: 900 + id,
            activeOrderNumber: 'ORD-90$id',
          ),
      ]);

      final savedTables = await SettingsService.instance.getLocalTables();
      expect(savedTables.length, equals(5));
      for (var id = 1; id <= 5; id++) {
        final t = savedTables.firstWhere((row) => row.id == id);
        expect(t.status, equals('Occupied'));
        expect(t.hasActiveOrder, isTrue);
        expect(t.activeOrderId, equals(900 + id));
      }
    });
  });

  group('Test 6: Socket.IO Disconnection & Reconnection synchronization', () {
    test('catches up missed KitchenIn & post-disconnect Completed receipts without printing pre-disconnect history', () async {
      final disconnectTime =
          DateTime.now().toUtc().subtract(const Duration(seconds: 20));
      final preDisconnectIso =
          disconnectTime.subtract(const Duration(minutes: 10)).toIso8601String();
      final duringDisconnectIso =
          disconnectTime.add(const Duration(seconds: 5)).toIso8601String();

      final settledOrderIds = <int>[];
      final printedOrderNumbers = <String>[];

      final repo = _FakeFloorRepo()
        ..floors = [FloorModel(id: 1, name: 'Main')]
        ..tables = [
          TableModel(
            id: 1,
            floorId: 1,
            floorName: 'Main',
            tableName: 'T1',
            status: 'Available',
            hasActiveOrder: false,
          ),
        ];
      FloorPlanState.instance.repository = repo;
      FloorPlanState.instance.resolveBusinessId = () async => '100';
      await FloorPlanState.instance.resetForTests();
      await FloorPlanState.instance.ensureLoaded();
      final syncBeforeReconnect = repo.syncStatusesCount;

      final client = MockClient((req) async {
        final path = req.url.path;
        final q = req.url.queryParameters;

        if (path == '/api/orders' && req.method == 'GET') {
          if (q['order_type'] == 'DineIn' && q['status'] == 'KitchenIn') {
            return _json({
              'success': true,
              'orders': [
                {
                  'id': 7001,
                  'order_number': 'ORD-7001',
                  'order_type': 'DineIn',
                  'order_status': 'KitchenIn',
                  'table_id': 1,
                  'table_name': 'T1',
                  'created_at': duringDisconnectIso,
                }
              ],
            });
          }
          if (q['status'] == 'Completed') {
            return _json({
              'success': true,
              'orders': [
                {
                  'id': 9001,
                  'order_number': 'ORD-9001',
                  'order_type': 'QuickSale',
                  'order_status': 'Completed',
                  'terminal_id': 2,
                  'terminal_type': 'Sub',
                  'print_receipt': true,
                  'updated_at': duringDisconnectIso,
                },
                {
                  'id': 9002,
                  'order_number': 'ORD-9002',
                  'order_type': 'QuickSale',
                  'order_status': 'Completed',
                  'terminal_id': 2,
                  'terminal_type': 'Sub',
                  'print_receipt': true,
                  'updated_at': preDisconnectIso,
                },
                {
                  'id': 9003,
                  'order_number': 'ORD-9003',
                  'order_type': 'QuickSale',
                  'order_status': 'Completed',
                  'payment_method': 'Cash',
                  'terminal_id': 2,
                  'terminal_type': 'Sub',
                  'print_receipt': true,
                  'subtotal': 100.0,
                  'discount_amount': 0.0,
                  'tax_percentage': 5.0,
                  'tax_amount': 5.0,
                  'grand_total': 105.0,
                  'created_at': duringDisconnectIso,
                  'updated_at': duringDisconnectIso,
                  'items': [
                    {
                      'product_id': 1,
                      'product_name': 'Dosa',
                      'quantity': 1,
                      'price': 100.0,
                    }
                  ],
                },
              ],
            });
          }
          return _json({'success': true, 'orders': []});
        }
        if (path == '/api/orders/7001/kitchen-batch' && req.method == 'POST') {
          return _json({
            'claimed': true,
            'batch_id': 77,
            'first_send': true,
            'new_items': [
              {
                'product_id': 1,
                'product_name': 'Idli',
                'quantity': 1,
                'price': 50.0,
              }
            ],
            'void_items': [],
          });
        }
        if (path.contains('/kitchen-batch/') && path.endsWith('/settle')) {
          settledOrderIds.add(7001);
          return _json({'success': true});
        }
        if (path == '/api/orders/7001' && req.method == 'GET') {
          return _json({
            'success': true,
            'order': {
              'id': 7001,
              'order_number': 'ORD-7001',
              'order_type': 'DineIn',
              'order_status': 'KitchenIn',
              'table_id': 1,
              'table_name': 'T1',
            },
          });
        }
        if (path == '/api/orders/9003' && req.method == 'GET') {
          return _json({
            'success': true,
            'order': {
              'id': 9003,
              'order_number': 'ORD-9003',
              'order_type': 'QuickSale',
              'order_status': 'Completed',
              'payment_method': 'Cash',
              'terminal_id': 2,
              'terminal_type': 'Sub',
              'print_receipt': true,
              'subtotal': 100.0,
              'discount_amount': 0.0,
              'tax_percentage': 5.0,
              'tax_amount': 5.0,
              'grand_total': 105.0,
              'created_at': duringDisconnectIso,
              'updated_at': duringDisconnectIso,
              'items': [
                {
                  'product_id': 1,
                  'product_name': 'Dosa',
                  'quantity': 1,
                  'price': 100.0,
                }
              ],
            },
          });
        }
        if (path == '/api/printer-groups') {
          return _json({'success': true, 'printer_groups': []});
        }
        return _json({'success': true});
      });

      OrderService.instance.client = client;
      PrinterService.instance.client = client;
      PrinterService.instance.sendReceiptOverride = (_, receipt) async {
        printedOrderNumbers.add(receipt.order.orderNumber ?? '');
      };

      await SocketService.instance.connect();
      KitchenAutoPrint.instance.start();
      ReceiptAutoPrint.instance.start();
      ReceiptAutoPrint.instance.markAsPrinted(9001);

      SocketService.instance
          .emitReconnectedForTest(disconnectedAt: disconnectTime);

      for (var i = 0; i < 25; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await PrinterJobQueue.instance.drainAll();
        if (settledOrderIds.contains(7001) &&
            printedOrderNumbers.contains('ORD-9003') &&
            repo.syncStatusesCount > syncBeforeReconnect) {
          break;
        }
      }

      expect(settledOrderIds, contains(7001));
      expect(printedOrderNumbers, contains('ORD-7001'));
      expect(printedOrderNumbers, contains('ORD-9003'));
      expect(printedOrderNumbers, isNot(contains('ORD-9001')));
      expect(printedOrderNumbers, isNot(contains('ORD-9002')));
      expect(repo.syncStatusesCount, greaterThan(syncBeforeReconnect));
    });
  });

  group('Test 7: HTTP Debounce, Source Filtering, Latest-Request-Wins & Stock Batching', () {
    testWidgets('SmartOrderingScreen filters non-SmartOrdering events, debounces 10 events to 1 request, and enforces latest-request-wins', (tester) async {
      var fetchCount = 0;
      Completer<List<Map<String, dynamic>>>? activeCompleter;

      final client = MockClient((req) async {
        if (req.url.path == '/api/orders' && req.method == 'GET') {
          fetchCount++;
          final completer = activeCompleter;
          if (completer != null && !completer.isCompleted) {
            final orders = await completer.future;
            return _json({'success': true, 'orders': orders});
          }
          return _json({
            'success': true,
            'orders': [
              {
                'id': 1,
                'order_number': 'SO-INIT',
                'order_type': 'QuickSale',
                'order_source': 'SmartOrdering',
                'order_status': 'Pending',
                'grand_total': 100.0,
                'created_at': DateTime.now().toUtc().toIso8601String(),
                'items': [],
              }
            ],
          });
        }
        return _json({'success': true});
      });

      OrderService.instance.client = client;
      SettingsService.instance.client = client;
      CashFloatService.instance.client = client;
      TerminalService.instance.client = client;

      await SocketService.instance.connect();

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: SmartOrderingScreen()),
        ),
      );
      await tester.pumpAndSettle();

      final initialFetches = fetchCount;
      expect(find.textContaining('SO-INIT'), findsWidgets);

      // 1. Fire 5 Sub-Terminal (non-SmartOrdering) events -> must trigger 0 fetches
      for (var i = 10; i < 15; i++) {
        SocketService.instance.emitOrderCreatedForTest(
          _orderEvent(
            orderId: i,
            orderNumber: 'SUB-$i',
            terminalId: 2,
            terminalType: 'Sub',
            orderType: 'DineIn',
            orderStatus: 'KitchenIn',
            grandTotal: 150.0,
          ),
        );
      }
      await tester.pump(const Duration(milliseconds: 500));
      expect(fetchCount, equals(initialFetches));

      // 2. Fire 10 simultaneous SmartOrdering events -> debounced into 1 HTTP refresh
      for (var i = 20; i < 30; i++) {
        SocketService.instance.emitOrderCreatedForTest(
          _orderEvent(
            orderId: i,
            orderNumber: 'SO-$i',
            terminalId: null,
            terminalName: 'Smart Ordering',
            terminalType: 'SmartOrdering',
            orderSource: 'SmartOrdering',
            orderType: 'QuickSale',
            orderStatus: 'Pending',
          ),
        );
      }
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(fetchCount, equals(initialFetches + 1));

      // 3. Latest-request-wins: stale response resolving AFTER fresh response must NOT overwrite UI
      final cStale = Completer<List<Map<String, dynamic>>>();
      final cFresh = Completer<List<Map<String, dynamic>>>();

      activeCompleter = cStale;
      await tester.tap(find.text('Refresh').first);
      await tester.pump(const Duration(milliseconds: 20));

      activeCompleter = cFresh;
      await tester.tap(find.text('Refresh').first);
      await tester.pump(const Duration(milliseconds: 20));

      cFresh.complete([
        {
          'id': 99,
          'order_number': 'SO-FRESH',
          'order_type': 'QuickSale',
          'order_source': 'SmartOrdering',
          'order_status': 'Pending',
          'grand_total': 250.0,
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'items': [],
        }
      ]);
      await tester.pumpAndSettle();
      expect(find.textContaining('SO-FRESH'), findsWidgets);

      cStale.complete([
        {
          'id': 98,
          'order_number': 'SO-STALE',
          'order_type': 'QuickSale',
          'order_source': 'SmartOrdering',
          'order_status': 'Pending',
          'grand_total': 50.0,
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'items': [],
        }
      ]);
      await tester.pumpAndSettle();
      expect(find.textContaining('SO-FRESH'), findsWidgets);
      expect(find.textContaining('SO-STALE'), findsNothing);
    });

    test('ProductCatalog.applyStockUpdates batches multiple product stock mutations into 1 ChangeNotifier tick', () async {
      final productCache = InMemoryProductCache();
      ProductRepository.instance.cache = productCache;
      ProductCatalog.instance.resolveBusinessId = () async => '100';
      await ProductCatalog.instance.resetForTests();
      await productCache.replaceCatalog(
        businessId: '100',
        categories: [CategoryModel(id: 1, name: 'Mains')],
        products: [
          ProductModel(
            id: 1,
            name: 'Item A',
            price: 10.0,
            categoryId: 1,
            trackStock: true,
            stock: 50,
          ),
          ProductModel(
            id: 2,
            name: 'Item B',
            price: 20.0,
            categoryId: 1,
            trackStock: true,
            stock: 40,
          ),
        ],
        syncedAt: DateTime.now(),
      );
      await ProductCatalog.instance.ensureLoaded();

      var notifyCount = 0;
      void listener() => notifyCount++;
      ProductCatalog.instance.addListener(listener);
      addTearDown(() => ProductCatalog.instance.removeListener(listener));

      await ProductCatalog.instance.applyStockUpdates([
        {'product_id': 1, 'stock': 42, 'track_stock': true},
        {'product_id': 2, 'stock': 31, 'track_stock': true},
      ]);

      expect(notifyCount, equals(1));
      expect(
        ProductCatalog.instance.products.firstWhere((p) => p.id == 1).stock,
        equals(42),
      );
      expect(
        ProductCatalog.instance.products.firstWhere((p) => p.id == 2).stock,
        equals(31),
      );
    });
  });
}
