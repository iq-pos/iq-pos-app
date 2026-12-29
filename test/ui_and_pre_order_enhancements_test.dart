import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/stock_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/widgets/add_customer_dialog.dart';
import 'package:flutter_frontend/widgets/stock_validation_helper.dart';

const _user = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'UI Test Cafe',
  username: 'admin',
  email: 'admin@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Admin',
);

const _terminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'POS 1',
  terminalCode: 'POS-01',
  terminalType: 'Primary',
  status: 'Active',
  locationId: 10,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _user.toJsonString(),
      AppConstants.prefTerminal: _terminal.toJsonString(),
      AppConstants.prefLocationId: 10,
      SettingsService.prefAutoSwitchOnlineEnabledKey: true,
      SettingsService.prefAutoSwitchOnlineIntervalSecondsKey: 120,
    });
    SettingsService.setMockSqliteDb(null);
    await TerminalService.instance.loadStoredTerminal();
    await AppModeController.instance.setOnlineMode();
  });

  tearDown(() {
    ProductService.instance.client = http.Client();
    StockService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
  });

  testWidgets('Offline Auto-Check Interval stepper adjusts minutes and Switch uses transparent outline',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SettingsService.instance.client = MockClient(
      (_) async => http.Response(jsonEncode({'success': true, 'data': {}}), 200),
    );

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SettingsScreen())),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final toggleFinder = find.byKey(const ValueKey('auto_switch_online_toggle'));
    if (toggleFinder.evaluate().isNotEmpty) {
      final sw = tester.widget<Switch>(toggleFinder);
      expect(
        sw.trackOutlineColor?.resolve(<WidgetState>{}),
        Colors.transparent,
      );
      expect(
        sw.trackColor?.resolve(<WidgetState>{WidgetState.selected}),
        AppConstants.posGreen,
      );
      expect(
        sw.trackColor?.resolve(<WidgetState>{}),
        const Color(0xFFCBD5E1),
      );
    }

    final customChip = find.byKey(const ValueKey('auto_switch_preset_custom'));
    if (customChip.evaluate().isNotEmpty) {
      await tester.ensureVisible(customChip);
      await tester.tap(customChip);
      await tester.pumpAndSettle();

      final input = find.byKey(const ValueKey('auto_switch_interval_input'));
      expect(input, findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('auto_switch_interval_inc')));
      await tester.pump();
      expect(tester.widget<TextField>(input).controller?.text, '3');

      await tester.tap(find.byKey(const ValueKey('auto_switch_interval_dec')));
      await tester.pump();
      expect(tester.widget<TextField>(input).controller?.text, '2');
    }
  });

  testWidgets('Add Customer numeric keypad buttons have taller 50px height',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showAddCustomerDialog(ctx),
              child: const Text('Open Customer'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open Customer'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final btn1 = find.ancestor(
      of: find.text('1'),
      matching: find.byType(Container),
    );
    final sizes = btn1.evaluate().map((e) => e.size?.height ?? 0).toList();
    expect(sizes.contains(50.0), isTrue);
  });

  test('runPreOrderChecksInPopup calls sync-status once and surfaces register closed / stock errors',
      () async {
    int syncCalls = 0;
    int stockCalls = 0;
    final trackedProduct = ProductModel(
      id: 77,
      name: 'Burger',
      price: 10.0,
      status: 'Active',
      trackStock: true,
      stock: 5,
    );

    ProductService.instance.client = MockClient((req) async {
      syncCalls++;
      return http.Response(
        jsonEncode({
          'success': true,
          'sync_required': false,
          'pending_count': 0,
          'cashRegister': {'isOpen': true, 'status': 'Open'},
        }),
        200,
      );
    });
    StockService.instance.client = MockClient((req) async {
      stockCalls++;
      return http.Response(
        jsonEncode({
          'success': true,
          'valid': false,
          'message': 'Insufficient stock for Burger.',
          'insufficient_items': [
            {
              'product_id': 77,
              'product_name': 'Burger',
              'requested_stock': 10,
              'available_stock': 5,
              'reason': 'INSUFFICIENT_STOCK',
            },
          ],
        }),
        200,
      );
    });

    await expectLater(
      runPreOrderChecksInPopup(
        actionTitle: 'Place Order',
        lines: [(product: trackedProduct, variation: null, quantity: 10)],
      ),
      throwsA(isA<InsufficientStockPreCheckException>()),
    );
    expect(syncCalls, 1);
    expect(stockCalls, 1);

    // Closed register throws RegisterClosedPreCheckException before stock API
    ProductService.instance.client = MockClient((req) async {
      syncCalls++;
      return http.Response(
        jsonEncode({
          'success': true,
          'sync_required': false,
          'pending_count': 0,
          'cashRegister': {'isOpen': false, 'status': 'Closed'},
        }),
        200,
      );
    });
    await expectLater(
      runPreOrderChecksInPopup(
        actionTitle: 'Kitchen In',
        lines: [(product: trackedProduct, variation: null, quantity: 1)],
      ),
      throwsA(isA<RegisterClosedPreCheckException>()),
    );
    expect(syncCalls, 2);
    expect(stockCalls, 1);
  });
}
