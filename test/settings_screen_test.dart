import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';

/// Reads a Save button's enabled state — the card's "is anything pending?" flag.
bool _isEnabled(WidgetTester tester, String label) {
  final button = tester.widget<ElevatedButton>(
    find.widgetWithText(ElevatedButton, label),
  );
  return button.onPressed != null;
}

Future<void> _pumpSettings(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1400, 2800);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SettingsScreen())));
  await tester.runAsync(() async {
    await Future.delayed(const Duration(milliseconds: 100));
  });
  await tester.pump();
}

void main() {
  late ffi.Database db;

  setUpAll(() async {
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

  setUp(() async {
    await db.delete('app_settings');
    await db.delete('floors');

    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'settings': {
            'tax_percentage': '5.0',
            'product_grid_columns': '4',
            'ods_card_grid_columns': '4',
            'show_product_images': 'true',
            'register_with_password': 'false',
            'smart_ordering_base_url': 'https://iq-smart-ordering.vercel.app',
          },
          'floors': [],
          'tables': [],
        }),
        200,
      );
    });
    SettingsService.instance.client = client;
    FloorTableService.instance.client = client;

    SharedPreferences.setMockInitialValues({
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
      SettingsService.prefOdsGridColumnsKey: 4,
    });
  });

  testWidgets('every configuration card renders with its own Save button',
      (tester) async {
    await _pumpSettings(tester);

    expect(find.text('Product Grid Layout Settings'), findsOneWidget);
    expect(find.text('Floor & Table Management'), findsOneWidget);
    expect(find.text('Tax Percentage Settings'), findsOneWidget);

    expect(find.widgetWithText(ElevatedButton, 'Save Grid Layout'), findsOneWidget);
    expect(find.widgetWithText(ElevatedButton, 'Save Tax Rate'), findsOneWidget);
  });

  testWidgets('Save buttons stay disabled until that card is edited',
      (tester) async {
    await _pumpSettings(tester);

    expect(_isEnabled(tester, 'Save Grid Layout'), isFalse);
    expect(_isEnabled(tester, 'Save Tax Rate'), isFalse);

    await tester.tap(find.text('6 per row').first);
    await tester.pump();

    // Only the edited card arms its Save button.
    expect(_isEnabled(tester, 'Save Grid Layout'), isTrue);
    expect(_isEnabled(tester, 'Save Tax Rate'), isFalse);
  });

  testWidgets('grid selection is not persisted until Save is pressed',
      (tester) async {
    await _pumpSettings(tester);

    await tester.tap(find.text('7 per row'));
    await tester.pump();

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(SettingsService.prefGridColumnsKey), 4);

    await tester.tap(find.widgetWithText(ElevatedButton, 'Save Grid Layout'));
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();

    expect(prefs.getInt(SettingsService.prefGridColumnsKey), 7);
    expect(find.textContaining('Grid settings saved'), findsOneWidget);
    // Saved, so nothing is pending any more.
    expect(_isEnabled(tester, 'Save Grid Layout'), isFalse);
  });

  testWidgets('editing the tax field arms only the tax card', (tester) async {
    await _pumpSettings(tester);

    final taxField = find.widgetWithText(TextFormField, '5.0');
    expect(taxField, findsOneWidget);
    await tester.enterText(taxField, '9.0');
    await tester.pump();

    expect(_isEnabled(tester, 'Save Tax Rate'), isTrue);
    expect(_isEnabled(tester, 'Save Grid Layout'), isFalse);
  });

  testWidgets('an out-of-range tax rate is rejected with an inline error',
      (tester) async {
    await _pumpSettings(tester);

    final taxField = find.widgetWithText(TextFormField, '5.0');
    expect(taxField, findsOneWidget);
    await tester.enterText(taxField, '150');
    await tester.pump();
    await tester.tap(find.widgetWithText(ElevatedButton, 'Save Tax Rate'));
    await tester.runAsync(() async {
      await Future.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();

    expect(find.textContaining('between 0 and 100'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble(SettingsService.prefTaxKey), 5.0);
  });
}
