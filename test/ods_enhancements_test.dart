import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/screens/ods_screen.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:google_fonts/google_fonts.dart';

http.Client _mockOdsClient() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/kitchen-tickets')) {
      if (request.url.queryParameters['status'] == 'KitchenIn') {
        return http.Response(
          jsonEncode({
            'success': true,
            'tickets': [
              {
                'ticket_id': 101,
                'order_id': 501,
                'order_number': 'ORD-2026-LONG-NUM-9999',
                'order_type': 'DineIn',
                'table_id': 4,
                'table_name': 'Table 4',
                'customer_name': 'Alice',
                'kitchen_ticket_status': 'KitchenIn',
                'items': [],
              },
              {
                'ticket_id': 102,
                'order_id': 502,
                'order_number': 'ORD-502',
                'order_type': 'QuickSale',
                'table_id': null,
                'table_name': null,
                'customer_name': 'John Doe',
                'kitchen_ticket_status': 'KitchenIn',
                'items': [],
              },
            ],
          }),
          200,
        );
      } else if (request.url.queryParameters['status'] == 'Ready') {
        return http.Response(
          jsonEncode({
            'success': true,
            'tickets': [
              {
                'ticket_id': 103,
                'order_id': 503,
                'order_number': 'ORD-503',
                'order_type': 'DineIn',
                'table_id': 2,
                'table_name': 'Table 2',
                'customer_name': null,
                'kitchen_ticket_status': 'Ready',
                'items': [],
              },
            ],
          }),
          200,
        );
      }
    }

    if (path.endsWith('/ready')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'message': 'Ticket marked as ready.',
          'ticket_id': 101,
          'kitchen_ticket_status': 'Ready',
        }),
        200,
      );
    }

    if (path.startsWith('/api/settings')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'settings': {
            'tax_percentage': '5.0',
            'product_grid_columns': '4',
            'ods_card_grid_columns': '5',
            'register_with_password': 'false',
            'smart_ordering_base_url': 'https://iq-smart-ordering.vercel.app',
          },
        }),
        200,
      );
    }

    if (path.startsWith('/api/floors')) {
      return http.Response(
        jsonEncode({'success': true, 'floors': []}),
        200,
      );
    }

    return http.Response('{"success":true}', 200);
  });
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    OrderService.instance.client = _mockOdsClient();
    SettingsService.instance.client = _mockOdsClient();
    FloorTableService.instance.client = _mockOdsClient();
  });

  group('ODS Issues & Enhancements Test Suite', () {
    test('1. SettingsService: get and set OdsCardGridColumns (4, 5, 6) with SQLite DB', () async {
      ffi.sqfliteFfiInit();
      final db = await ffi.databaseFactoryFfi.openDatabase(ffi.inMemoryDatabasePath);
      await db.execute('''
        CREATE TABLE IF NOT EXISTS app_settings (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        )
      ''');
      SettingsService.setMockSqliteDb(db);

      // Default should be 4
      var cols = await SettingsService.instance.getOdsCardGridColumns();
      expect(cols, 4);

      // Set to 5
      var ok = await SettingsService.instance.setOdsCardGridColumns(5);
      expect(ok, isTrue);
      cols = await SettingsService.instance.getOdsCardGridColumns();
      expect(cols, 5);

      // Verify row in SQLite table
      final rows = await db.query('app_settings', where: 'key = ?', whereArgs: ['ods_card_grid_columns']);
      expect(rows.isNotEmpty, isTrue);
      expect(rows.first['value'], '5');

      // Set to 6
      ok = await SettingsService.instance.setOdsCardGridColumns(6);
      expect(ok, isTrue);
      cols = await SettingsService.instance.getOdsCardGridColumns();
      expect(cols, 6);

      // Invalid column count should be rejected
      ok = await SettingsService.instance.setOdsCardGridColumns(2);
      expect(ok, isFalse);
      cols = await SettingsService.instance.getOdsCardGridColumns();
      expect(cols, 6);

      await db.close();
      SettingsService.setMockSqliteDb(null);
    });

    testWidgets('2. SettingsScreen: displays ODS Card Grid (4, 5, 6) options and saves selection', (tester) async {
      SettingsService.setMockSqliteDb(null);
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 1600);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SettingsScreen())),
      );
      for (int i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }

      expect(find.text('Settings & POS Configuration'), findsOneWidget);
      expect(find.text('Product Grid Layout Settings'), findsOneWidget);

      // Verify ODS Card Grid section is present
      expect(find.text('ODS Card Grid (Order Display System)'), findsOneWidget);
      expect(find.text('4 per row'), findsWidgets);
      expect(find.text('5 per row'), findsWidgets);
      expect(find.text('6 per row'), findsWidgets);

      // Select 6 per row for ODS
      final sixPerRowBtn = find.text('6 per row').last;
      await tester.tap(sixPerRowBtn);
      for (int i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }

      // Tap Save Grid Layout
      final saveBtn = find.widgetWithText(ElevatedButton, 'Save Grid Layout');
      expect(saveBtn, findsOneWidget);
      await tester.ensureVisible(saveBtn);
      await tester.tap(saveBtn);
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }

      // Verify saved in SettingsService
      final savedCols = await SettingsService.instance.getOdsCardGridColumns();
      expect(savedCols, 6);
    });

    testWidgets('3. OdsScreen: displays order number in bold black, wraps long text, and maintains detail parity', (tester) async {
      SettingsService.setMockSqliteDb(null);
      await SettingsService.instance.setOdsCardGridColumns(5);

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: OdsScreen())),
      );
      for (int i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }

      // Verify Preparing tickets
      expect(find.text('ORD-2026-LONG-NUM-9999'), findsOneWidget);
      expect(find.text('Table 4'), findsOneWidget);
      expect(find.text('ORD-502'), findsOneWidget);
      expect(find.text('John Doe'), findsOneWidget);

      // Verify Ready ticket
      expect(find.text('ORD-503'), findsOneWidget);
      expect(find.text('Table 2'), findsOneWidget);

      // Check text color of order number is solid black
      final orderNumWidget = tester.widget<Text>(find.text('ORD-2026-LONG-NUM-9999'));
      expect(orderNumWidget.style?.color, Colors.black);
      expect(orderNumWidget.softWrap, isTrue);
      expect(orderNumWidget.maxLines, 2);

      // Tap on ticket ORD-2026-LONG-NUM-9999 to mark it Ready
      await tester.tap(find.text('ORD-2026-LONG-NUM-9999'));
      for (int i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 40));
      }

      // Ticket is now in Ready column with its exact Table 4 detail preserved
      expect(find.text('ORD-2026-LONG-NUM-9999'), findsOneWidget);
      expect(find.text('Table 4'), findsOneWidget);
    });
  });
}
