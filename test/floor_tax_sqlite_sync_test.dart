import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/screens/dine_in_screen.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';

void main() {
  late ffi.Database db;
  int apiSettingsCallCount = 0;
  int apiFloorsCallCount = 0;

  setUpAll(() async {
    GoogleFonts.config.allowRuntimeFetching = false;
    ffi.sqfliteFfiInit();
    db = await ffi.databaseFactoryFfi.openDatabase(ffi.inMemoryDatabasePath);
    await db.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS floors (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        table_count INTEGER DEFAULT 0
      )
    ''');
    SettingsService.setMockSqliteDb(db);
  });

  tearDownAll(() async {
    SettingsService.setMockSqliteDb(null);
    await db.close();
  });

  http.Client createMockClient({
    double taxRate = 8.5,
    List<Map<String, dynamic>>? floorsList,
  }) {
    final floors = floorsList ??
        [
          {'id': 1, 'name': 'Ground Floor', 'table_count': 4},
          {'id': 2, 'name': 'First Floor', 'table_count': 6},
        ];

    return MockClient((request) async {
      final path = request.url.path;

      if (path.startsWith('/api/products')) {
        return http.Response(jsonEncode({'success': true, 'products': []}), 200);
      }

      if (path.startsWith('/api/categories')) {
        return http.Response(jsonEncode({'success': true, 'categories': []}), 200);
      }

      if (path.startsWith('/api/orders')) {
        return http.Response(jsonEncode({'success': true, 'orders': []}), 200);
      }

      if (path.startsWith('/api/settings')) {
        apiSettingsCallCount++;
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'success': true,
              'settings': {
                'tax_percentage': taxRate.toString(),
                'product_grid_columns': '4',
                'ods_card_grid_columns': '5',
                'smart_ordering_base_url': 'https://iq-smart-ordering.vercel.app',
                'register_with_password': 'false',
              },
            }),
            200,
          );
        } else if (request.method == 'POST') {
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Setting updated',
            }),
            200,
          );
        }
      }

      if (path.startsWith('/api/floors')) {
        apiFloorsCallCount++;
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'success': true,
              'floors': floors,
            }),
            200,
          );
        } else if (request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'floor': {
                'id': 3,
                'name': body['name'] ?? 'Rooftop',
                'table_count': 0,
              },
            }),
            200,
          );
        } else if (request.method == 'PUT') {
          return http.Response(
            jsonEncode({'success': true, 'message': 'Floor updated'}),
            200,
          );
        } else if (request.method == 'DELETE') {
          return http.Response(
            jsonEncode({'success': true, 'message': 'Floor deleted'}),
            200,
          );
        }
      }

      if (path.startsWith('/api/tables')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'tables': [
              {
                'id': 10,
                'floor_id': 1,
                'table_name': 'T-1',
                'status': 'Available',
                'capacity': 4,
              }
            ],
          }),
          200,
        );
      }

      return http.Response('{"success":true}', 200);
    });
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    apiSettingsCallCount = 0;
    apiFloorsCallCount = 0;

    await db.delete('app_settings');
    await db.delete('floors');

    final defaultClient = createMockClient();
    ProductService.instance.client = defaultClient;
    CategoryService.instance.client = defaultClient;
    OrderService.instance.client = defaultClient;
    FloorTableService.instance.client = defaultClient;
    SettingsService.instance.client = defaultClient;

    ProductRepository.instance.cache = InMemoryProductCache();
    await ProductCatalog.instance.resetForTests();
  });

  group('Floor & Tax SQLite Storage and Local-First Sync Suite', () {
    test('1. Tax: setTaxPercentage saves to SQLite and getTaxPercentage loads from SQLite without API call', () async {
      SettingsService.instance.client = createMockClient(taxRate: 12.0);

      // Save tax to SQLite (e.g. 7.5%)
      final saveRes = await SettingsService.instance.setTaxPercentage(7.5);
      expect(saveRes['success'], isTrue);

      // Verify row in SQLite table
      final rows = await db.query('app_settings', where: 'key = ?', whereArgs: ['tax_percentage']);
      expect(rows.isNotEmpty, isTrue);
      expect(rows.first['value'], '7.5');

      // Reset API call count
      apiSettingsCallCount = 0;

      // getTaxPercentage should read directly from SQLite without calling GET /api/settings
      final tax = await SettingsService.instance.getTaxPercentage();
      expect(tax, 7.5);
      expect(apiSettingsCallCount, 0); // ZERO API calls
    });

    test('2. Floor: FloorTableService.getFloors reads from SQLite without calling /api/floors', () async {
      // Pre-seed SQLite with 2 floors
      await SettingsService.instance.saveFloorsToSqlite([
        FloorModel(id: 1, name: 'Ground Floor', tableCount: 4),
        FloorModel(id: 2, name: 'First Floor', tableCount: 6),
      ]);

      FloorTableService.instance.client = createMockClient();
      apiFloorsCallCount = 0;

      // Call getFloors()
      final res = await FloorTableService.instance.getFloors();
      expect(res['success'], isTrue);
      final floors = res['floors'] as List<FloorModel>;
      expect(floors.length, 2);
      expect(floors[0].name, 'Ground Floor');
      expect(floors[1].name, 'First Floor');

      // Verify ZERO API calls were made to /api/floors
      expect(apiFloorsCallCount, 0);
    });

    test('3. Floor mutations: addFloor, updateFloor, deleteFloor synchronize SQLite immediately', () async {
      FloorTableService.instance.client = createMockClient();

      // 1. Add Floor
      final addRes = await FloorTableService.instance.addFloor('Rooftop');
      expect(addRes['success'], isTrue);

      var sqliteFloors = await SettingsService.instance.getFloorsFromSqlite();
      expect(sqliteFloors.any((f) => f.name == 'Rooftop'), isTrue);

      // 2. Update Floor
      final updateRes = await FloorTableService.instance.updateFloor(3, 'Rooftop Terrace');
      expect(updateRes['success'], isTrue);

      sqliteFloors = await SettingsService.instance.getFloorsFromSqlite();
      expect(sqliteFloors.any((f) => f.name == 'Rooftop Terrace'), isTrue);

      // 3. Delete Floor
      final deleteRes = await FloorTableService.instance.deleteFloor(3);
      expect(deleteRes['success'], isTrue);

      sqliteFloors = await SettingsService.instance.getFloorsFromSqlite();
      expect(sqliteFloors.any((f) => f.id == 3), isFalse);
    });

    test('4. Sync Settings: syncSettings fetches fresh data from API and updates SQLite', () async {
      SettingsService.instance.client = createMockClient(
        taxRate: 10.0,
        floorsList: [
          {'id': 1, 'name': 'VIP Lounge', 'table_count': 5},
          {'id': 2, 'name': 'Outdoor Patio', 'table_count': 8},
        ],
      );

      // Trigger syncSettings
      final syncRes = await SettingsService.instance.syncSettings();
      expect(syncRes['success'], isTrue);
      expect(syncRes['tax'], 10.0);
      expect(syncRes['floorCount'], 2);

      // Verify SQLite tax percentage
      final tax = await SettingsService.instance.getTaxPercentage();
      expect(tax, 10.0);

      // Verify SQLite floors
      final floors = await SettingsService.instance.getFloorsFromSqlite();
      expect(floors.length, 2);
      expect(floors[0].name, 'VIP Lounge');
      expect(floors[1].name, 'Outdoor Patio');

      // Verify getLocalTax and getLocalFloors
      expect(await SettingsService.instance.getLocalTax(), 10.0);
      final localFloors = await SettingsService.instance.getLocalFloors();
      expect(localFloors.length, 2);
    });

    test('5. Dine-In Navigation: loads Tax and Floors from SQLite without network API calls', () async {
      // Pre-seed SQLite with tax and floors
      await SettingsService.instance.setTaxPercentage(6.0);
      await SettingsService.instance.saveFloorsToSqlite([
        FloorModel(id: 1, name: 'Main Hall', tableCount: 10),
      ]);

      apiSettingsCallCount = 0;
      apiFloorsCallCount = 0;

      // Simulate the exact calls made when navigating to Dine-In Screen (_fetchDineInData)
      final tax = await SettingsService.instance.getTaxPercentage();
      final floorRes = await FloorTableService.instance.getFloors();

      expect(tax, 6.0);
      expect(floorRes['success'], true);
      final floors = floorRes['floors'] as List<FloorModel>;
      expect(floors.length, 1);
      expect(floors.first.name, 'Main Hall');

      // Verify ZERO API calls to /api/settings and /api/floors
      expect(apiSettingsCallCount, 0);
      expect(apiFloorsCallCount, 0);
    });

    test('6. Settings: getLocalTax, getLocalFloors and getLastSyncedSettingsAt return stored SQLite data', () async {
      await SettingsService.instance.setTaxPercentage(7.5);
      await SettingsService.instance.saveFloorsToSqlite([
        FloorModel(id: 1, name: 'Terrace Lounge', tableCount: 5),
        FloorModel(id: 2, name: 'Balcony', tableCount: 3),
      ]);

      expect(await SettingsService.instance.getLocalTax(), 7.5);
      final floors = await SettingsService.instance.getLocalFloors();
      expect(floors.length, 2);
      expect(floors[0].name, 'Terrace Lounge');
      expect(floors[1].name, 'Balcony');
    });

    test('7. Unified Sync Endpoint: single /api/settings/sync call stores Taxes, Floors, Tables, and Payment Types in SharedPreferences', () async {
      final requestedPaths = <String>[];
      SettingsService.instance.client = MockClient((request) async {
        requestedPaths.add(request.url.path);
        if (request.url.path == '/api/settings/sync') {
          return http.Response(
            jsonEncode({
              'success': true,
              'synced_at': '2026-11-11T10:00:00.000Z',
              'settings': {
                'tax_percentage': '12.5',
                'smart_ordering_base_url': 'https://menu.example.com',
              },
              'tax_percentage': 12.5,
              'floors': [
                {'id': 1, 'name': 'Main Hall', 'table_count': 2},
                {'id': 2, 'name': 'Rooftop', 'table_count': 1},
              ],
              'tables': [
                {'id': 10, 'floor_id': 1, 'floor_name': 'Main Hall', 'table_name': 'T1', 'status': 'Available'},
                {'id': 11, 'floor_id': 1, 'floor_name': 'Main Hall', 'table_name': 'T2', 'status': 'Reserved'},
                {'id': 20, 'floor_id': 2, 'floor_name': 'Rooftop', 'table_name': 'R1', 'status': 'Available'},
              ],
              'payment_methods': [
                {'id': 1, 'name': 'Cash', 'code': 'cash', 'available_in': 'Both', 'is_enabled': 1, 'display_order': 1},
                {'id': 2, 'name': 'Card', 'code': 'card', 'available_in': 'POS', 'is_enabled': 1, 'display_order': 2},
                {'id': 3, 'name': 'Online Pay', 'code': 'online', 'available_in': 'Smart Ordering', 'is_enabled': 1, 'display_order': 3},
                {'id': 4, 'name': 'Disabled Wallet', 'code': 'wallet', 'available_in': 'POS', 'is_enabled': 0, 'display_order': 4},
              ],
            }),
            200,
          );
        }
        return http.Response('{"success":false}', 404);
      });

      final syncRes = await SettingsService.instance.syncSettings(shiftId: 42);
      expect(syncRes['success'], isTrue);
      expect(syncRes['tax'], 12.5);
      expect(syncRes['floorCount'], 2);
      expect(syncRes['tableCount'], 3);
      expect(syncRes['paymentMethodCount'], 4);
      expect(requestedPaths, ['/api/settings/sync']);

      // Verify all four datasets in SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getDouble(SettingsService.prefSyncedTaxKey), 12.5);
      expect(prefs.containsKey(SettingsService.prefSyncedFloorsKey), isTrue);
      expect(prefs.containsKey(SettingsService.prefSyncedTablesKey), isTrue);
      expect(prefs.containsKey(SettingsService.prefSyncedPaymentMethodsKey), isTrue);
      expect(prefs.containsKey(SettingsService.prefSyncedPosPaymentMethodsKey), isTrue);
      expect(prefs.getInt(SettingsService.prefSyncedShiftIdKey), 42);

      // Verify local helpers read from SharedPreferences cleanly
      expect(await SettingsService.instance.getLocalTax(), 12.5);
      expect((await SettingsService.instance.getLocalFloors()).map((f) => f.name).toList(), ['Main Hall', 'Rooftop']);
      expect((await SettingsService.instance.getLocalTables()).length, 3);
      expect((await SettingsService.instance.getLocalTables(floorId: 1)).map((t) => t.tableName).toList(), ['T1', 'T2']);
      expect((await SettingsService.instance.getLocalTables(floorId: 2)).map((t) => t.tableName).toList(), ['R1']);

      final posMethods = await SettingsService.instance.getLocalPaymentMethods(
        enabledOnly: true,
        channel: 'pos',
      );
      expect(posMethods.map((m) => m['name']).toList(), ['Cash', 'Card']);
      final allMethods = await SettingsService.instance.getLocalPaymentMethods();
      expect(allMethods.length, 4);

      // Reset request tracker and ensure FloorTableService.getTables & SettingsService.getPaymentMethods make 0 HTTP calls
      requestedPaths.clear();
      final tablesRes = await FloorTableService.instance.getTables(floorId: 2);
      expect(tablesRes['success'], isTrue);
      expect((tablesRes['tables'] as List<TableModel>).map((t) => t.tableName).toList(), ['R1']);
      final pmRes = await SettingsService.instance.getPaymentMethods(enabledOnly: true, channel: 'pos');
      expect(pmRes.map((m) => m['name']).toList(), ['Cash', 'Card']);
      expect(requestedPaths, isEmpty);
    });
  });
}
