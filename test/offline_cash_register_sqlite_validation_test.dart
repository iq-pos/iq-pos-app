import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_cache_sqlite.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/location_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/location_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/widgets/cash_float/register_closed_dialog.dart';

const _user = UserModel(
  id: 101,
  businessId: '988',
  companyName: 'IQ Bistro',
  username: 'cashier',
  email: 'cashier@iq.test',
  role: 'Admin',
  status: 'Active',
);

const _loc20 = LocationModel(
  id: 20,
  businessId: '988',
  name: 'Airport Branch',
  locationCode: 'AP-02',
  status: 'Active',
);

const _primaryTerm = TerminalModel(
  id: 201,
  businessId: '988',
  locationId: 20,
  locationName: 'Airport Branch',
  locationCode: 'AP-02',
  terminalName: 'Airport Counter',
  terminalCode: 'AP-POS-1',
  terminalType: 'Primary',
  status: 'Active',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    ffi.sqfliteFfiInit();
    tempDir = await Directory.systemTemp.createTemp('pos_cash_sqlite_val_');
    OrderSqlite.directoryOverride = tempDir.path;
    OrderSqlite.instance.skipDbOpenForTest = false;
    SqliteProductCache.directoryOverride = tempDir.path;

    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'jwt-988',
      AppConstants.prefUser: _user.toJsonString(),
    });
    await OrderSqlite.instance.clear();
    await LocationService.instance.clearLocation(clearPersistent: true);
    await TerminalService.instance.clearTerminal(clearPersistent: true);
    await AppModeController.instance.setOfflineMode();
    CashFloatService.instance.isOpen.value = false;
    CashFloatService.instance.currentShift.value = null;

    await TerminalService.instance.selectTerminal(
      _primaryTerm,
      location: _loc20,
    );
  });

  tearDown(() async {
    CashFloatService.instance.client = http.Client();
    await AppModeController.instance.setOnlineMode();
    await OrderSqlite.instance.clear();
    await OrderSqlite.instance.close();
    OrderSqlite.directoryOverride = null;
    SqliteProductCache.directoryOverride = null;
    ProductRepository.instance.cache = InMemoryProductCache();
    await LocationService.instance.clearLocation(clearPersistent: true);
    await TerminalService.instance.clearTerminal(clearPersistent: true);
    if (tempDir.existsSync()) {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    }
  });

  test('Offline Mode validates Cash Register Open/Closed strictly from SQLite with zero HTTP calls', () async {
    var httpCalls = 0;
    CashFloatService.instance.client = MockClient((req) async {
      httpCalls++;
      throw StateError('HTTP must not be called in Offline Mode: ${req.url}');
    });

    // 1. No shift row in SQLite -> Closed even if stale in-memory isOpen is true.
    CashFloatService.instance.isOpen.value = true;
    expect(
      await CashFloatService.instance.validateOfflineCashRegisterFromSqlite(),
      isFalse,
    );
    expect(CashFloatService.instance.isOpen.value, isFalse);
    expect(CashFloatService.instance.currentShift.value, isNull);
    expect(httpCalls, 0);

    // 2. Open shift saved in SQLite -> Open even if in-memory isOpen is false.
    await OrderSqlite.instance.saveLocalCashShift({
      'id': 77,
      'client_shift_uuid': 'shift-uuid-77',
      'shift_number': 'SHIFT-77',
      'business_id': '988',
      'location_id': 20,
      'terminal_id': 201,
      'terminal_name': 'Airport Counter',
      'terminal_type': 'Primary',
      'opened_by_user_id': 101,
      'opened_by_username': 'cashier',
      'status': 'Open',
      'opened_at': '2026-12-21T08:00:00.000Z',
      'opening_float': 1500.0,
      'expected_cash': 1500.0,
      'sync_status': 'pending',
    });
    await OrderSqlite.instance.addLocalCashFloatTx({
      'client_tx_uuid': 'tx-uuid-1',
      'client_shift_uuid': 'shift-uuid-77',
      'shift_id': 77,
      'business_id': '988',
      'location_id': 20,
      'terminal_id': 201,
      'transaction_type': 'Opening Float',
      'amount': 1500.0,
      'reason': 'Opening Float',
      'user_id': 101,
      'username': 'cashier',
      'sync_status': 'pending',
    });

    CashFloatService.instance.isOpen.value = false;
    CashFloatService.instance.currentShift.value = null;

    // Simulate closing and reopening the database (app close + reopen).
    await OrderSqlite.instance.close();
    expect(
      await CashFloatService.instance.validateOfflineCashRegisterFromSqlite(),
      isTrue,
    );
    expect(CashFloatService.instance.isOpen.value, isTrue);
    expect(CashFloatService.instance.currentShift.value?.id, 77);
    final pendingCash = await OrderSqlite.instance.getPendingCashFloatSyncData(
      businessId: '988',
    );
    expect(pendingCash['shifts']!.length, 1);
    expect(pendingCash['transactions']!.length, 1);
    expect(httpCalls, 0);

    // 3. Closed shift in SQLite -> Closed even if stale in-memory isOpen is true.
    await OrderSqlite.instance.closeLocalCashShift(
      serverShiftId: 77,
      businessId: '988',
      locationId: 20,
    );
    CashFloatService.instance.isOpen.value = true;
    expect(
      await CashFloatService.instance.validateOfflineCashRegisterFromSqlite(),
      isFalse,
    );
    expect(CashFloatService.instance.isOpen.value, isFalse);
    expect(CashFloatService.instance.currentShift.value, isNull);
    expect(httpCalls, 0);
  });

  test('Closing and reopening app preserves Product SQLite data even when LocationService is initially null', () async {
    final prodCache = SqliteProductCache();
    ProductRepository.instance.cache = prodCache;
    await prodCache.open();

    // Seed products for business 988 location 20 and another business 777 location 10.
    await prodCache.replaceCatalog(
      businessId: '988',
      locationId: 20,
      categories: [CategoryModel(id: 1, name: 'Coffee')],
      products: [
        ProductModel(id: 11, name: 'Espresso', price: 120.0, categoryName: 'Coffee'),
      ],
      syncedAt: DateTime.now(),
    );
    await prodCache.replaceCatalog(
      businessId: '777',
      locationId: 10,
      categories: [CategoryModel(id: 2, name: 'Other')],
      products: [
        ProductModel(id: 22, name: 'Other Item', price: 50.0, categoryName: 'Other'),
      ],
      syncedAt: DateTime.now(),
    );

    // Simulate app restart before LocationService/TerminalService are loaded in memory.
    await TerminalService.instance.clearTerminal(); // keeps prefSavedTerminal & prefSavedLocation = loc 20
    expect(LocationService.instance.currentLocationId, isNull);

    // 1. Offline Mode loadFromCache must NOT clear business 988 loc 20 products.
    await AppModeController.instance.setOfflineMode();
    final offlineRead = await ProductRepository.instance.loadFromCache('988');
    expect(offlineRead.products.map((p) => p.name).toList(), ['Espresso']);

    // 2. Online Mode retainOnly without locationId must only drop business 777, keeping 988 loc 20.
    await AppModeController.instance.setOnlineMode();
    final dropped = await prodCache.retainOnly('988');
    expect(dropped, isTrue);
    final retained = await prodCache.read('988', locationId: 20);
    expect(retained.products.map((p) => p.name).toList(), ['Espresso']);
    final otherBiz = await prodCache.read('777', locationId: 10);
    expect(otherBiz.products, isEmpty);
  });

  testWidgets('checkOfflineRegisterFromSqlite shows setup dialog in Offline Mode when SQLite is closed, and is a no-op in Online Mode', (tester) async {
    await AuthService.instance.activateSession(user: _user, token: 'jwt-988');
    bool? lastResult;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                lastResult = await RegisterClosedDialog
                    .checkOfflineRegisterFromSqlite(context);
              },
              child: const Text('ACTION'),
            ),
          ),
        ),
      ),
    );

    // 1. Online Mode: no-op returning true even when in-memory isOpen is false.
    await AppModeController.instance.setOnlineMode();
    CashFloatService.instance.isOpen.value = false;
    await tester.tap(find.text('ACTION'));
    await tester.pumpAndSettle();
    expect(lastResult, isTrue);
    expect(find.byType(CashRegisterSetupDialog), findsNothing);

    // 2. Offline Mode with Closed register -> returns false & shows setup dialog.
    await AppModeController.instance.setOfflineMode();
    await tester.runAsync(() => OrderSqlite.instance.close());
    OrderSqlite.instance.skipDbOpenForTest = true;
    CashFloatService.instance.isOpen.value = false;
    await tester.tap(find.text('ACTION'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(CashRegisterSetupDialog), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(lastResult, isFalse);

    // 3. Offline Mode with Open register -> returns true & shows no dialog.
    CashFloatService.instance.isOpen.value = true;
    await tester.tap(find.text('ACTION'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(lastResult, isTrue);
    expect(find.byType(CashRegisterSetupDialog), findsNothing);
  });
}
