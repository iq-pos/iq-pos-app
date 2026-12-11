import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: jsonEncode({
        'id': 5,
        'business_id': '100',
        'username': 'cashier1',
        'email': 'cashier@test.com',
        'role': 'Staff',
      }),
    });
    SettingsService.setMockSqliteDb(null);
    SettingsService.instance.resetSyncInFlight();
    OrderSqlite.instance.skipDbOpenForTest = true;
    FloorTableRepository.instance.cache = InMemoryFloorTableCache();
    await TerminalService.instance.clearTerminal();
  });

  tearDown(() {
    SettingsService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
  });

  test('syncSettings saves sales_commission_enabled in local storage and OrderService sends it in payloads', () async {
    bool serverCommissionEnabled = false;
    final sentOrderPayloads = <Map<String, dynamic>>[];

    SettingsService.instance.client = MockClient((req) async {
      if (req.url.path == AppConstants.syncSettingsEndpoint) {
        return http.Response(
          jsonEncode({
            'success': true,
            'business_id': '100',
            'tax_percentage': 5.0,
            'round_off_enabled': false,
            'sales_commission_enabled': serverCommissionEnabled,
            'is_commission_enabled': serverCommissionEnabled,
            'settings': {
              'tax_percentage': '5.00',
              'round_off_enabled': 'false',
            },
            'floors': [],
            'tables': [],
            'payment_methods': [],
            'lan_printers': [],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'success': false}), 404);
    });

    OrderService.instance.client = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      sentOrderPayloads.add(body);
      return http.Response(
        jsonEncode({'success': true, 'order_id': 77, 'commission_amount': 0}),
        req.method == 'POST' ? 201 : 200,
      );
    });

    // 1. Sync when OFF
    final syncOff = await SettingsService.instance.syncSettings();
    expect(syncOff['success'], isTrue);
    expect(syncOff['salesCommissionEnabled'], isFalse);
    expect(await SettingsService.instance.getSalesCommissionEnabled(), isFalse);

    await OrderService.instance.placeOrder(
      businessId: '100',
      items: const [
        {'product_id': 1, 'product_name': 'Item', 'quantity': 1, 'price': 10.0}
      ],
      subtotal: 10.0,
      discountType: 'none',
      discountValue: 0.0,
      discountAmount: 0.0,
      taxPercentage: 0.0,
      taxAmount: 0.0,
      grandTotal: 10.0,
      orderStatus: OrderService.statusCompleted,
    );
    expect(sentOrderPayloads.last['sales_commission_enabled'], isFalse);

    // 2. Sync when ON and verify both placeOrder and updateOrderStatus send true
    serverCommissionEnabled = true;
    final syncOn = await SettingsService.instance.syncSettings();
    expect(syncOn['success'], isTrue);
    expect(syncOn['salesCommissionEnabled'], isTrue);
    expect(await SettingsService.instance.getSalesCommissionEnabled(), isTrue);

    await OrderService.instance.placeOrder(
      businessId: '100',
      items: const [
        {'product_id': 1, 'product_name': 'Item', 'quantity': 1, 'price': 10.0}
      ],
      subtotal: 10.0,
      discountType: 'none',
      discountValue: 0.0,
      discountAmount: 0.0,
      taxPercentage: 0.0,
      taxAmount: 0.0,
      grandTotal: 10.0,
      orderStatus: OrderService.statusCompleted,
    );
    expect(sentOrderPayloads.last['sales_commission_enabled'], isTrue);

    await OrderService.instance.updateOrderStatus(77, OrderService.statusCompleted);
    expect(sentOrderPayloads.last['sales_commission_enabled'], isTrue);
  });
}
