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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  final sampleFloor = FloorModel(
    id: 1,
    name: 'Main Dining',
    canvasWidth: 1200,
    canvasHeight: 800,
  );

  final sampleTable = TableModel(
    id: 101,
    floorId: 1,
    tableName: 'Table 5',
    pax: 4,
    status: 'Available',
    positionX: 100,
    positionY: 100,
    width: 120,
    height: 100,
    shape: 'rectangle',
  );

  setUp(() {
    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: '988',
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleAnalyticsDashboard: true,
        modulePrinters: true,
        moduleBarcode: true,
        moduleEmailConfiguration: true,
        moduleStockManagement: true,
        moduleSmartOrdering: true,
      ),
    );
    SettingsService.setMockSqliteDb(null);
    SharedPreferences.setMockInitialValues({
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
    });

    final client = MockClient((request) async {
      final url = request.url.toString();
      if (url.contains('/api/tables/101/qr') || url.contains('/qr')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'qr_url': 'https://iq-smart-ordering.vercel.app/menu?tableId=101&businessId=988',
            'qr_data_url': 'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
          }),
          200,
        );
      }

      if (url.contains('/api/floors')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'floors': [sampleFloor.toJson()],
            'tables': [sampleTable.toJson()],
          }),
          200,
        );
      }

      return http.Response(
        jsonEncode({
          'success': true,
          'settings': {
            'tax_percentage': '5.0',
            'smart_ordering_base_url': 'https://iq-smart-ordering.vercel.app',
          },
          'floors': [sampleFloor.toJson()],
          'tables': [sampleTable.toJson()],
        }),
        200,
      );
    });

    SettingsService.instance.client = client;
    FloorTableService.instance.client = client;
  });

  tearDown(() {
    BusinessModuleService.instance.resetToDefault();
  });

  Future<void> settle(WidgetTester tester, {int ticks = 15}) async {
    await tester.pump();
    for (var i = 0; i < ticks; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    tester.takeException();
  }

  Widget createSettingsScreenWidget({Size size = const Size(1280, 900)}) {
    return MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(size: size),
          child: const SettingsScreen(initialCategory: SettingsCategory.floorTableManagement),
        ),
      ),
    );
  }

  group('Floor & Table Management - Table Navigation to Smart Ordering Popup', () {
    testWidgets('Clicking Table option directly opens Table Smart Ordering popup', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createSettingsScreenWidget());
      await settle(tester);

      // Verify Table 5 is displayed in the tables grid
      expect(find.text('Table 5'), findsWidgets);

      // Verify popup is NOT open initially
      expect(find.text('Table 5 — Smart Ordering QR'), findsNothing);

      // Tap directly on the Table name text / tile (NOT the QR icon)
      final tableTextFinder = find.text('Table 5').first;
      await tester.tap(tableTextFinder);
      await settle(tester);

      // Verify the Table — Smart Ordering popup opens immediately
      expect(find.text('Table 5 — Smart Ordering QR'), findsOneWidget);
      expect(find.text('Floor: Main Dining · Unique ID: #101'), findsOneWidget);
      expect(find.descendant(of: find.byType(AlertDialog), matching: find.text('Export Table')), findsOneWidget);
      expect(find.text('Print QR'), findsOneWidget);

      // Close the dialog
      await tester.tap(find.byIcon(Icons.close_rounded));
      await settle(tester);
      expect(find.text('Table 5 — Smart Ordering QR'), findsNothing);
    });

    testWidgets('Clicking QR option also retains QR functionality and opens the popup', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(createSettingsScreenWidget());
      await settle(tester);

      // Click the QR icon in the table tile
      final qrIconFinder = find.byIcon(Icons.qr_code_2_rounded).first;
      await tester.tap(qrIconFinder);
      await settle(tester);

      // Verify popup opens
      expect(find.text('Table 5 — Smart Ordering QR'), findsOneWidget);

      // Close dialog
      await tester.tap(find.byIcon(Icons.close_rounded));
      await settle(tester);
      expect(find.text('Table 5 — Smart Ordering QR'), findsNothing);
    });
  });
}
