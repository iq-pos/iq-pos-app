import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/order_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('iq_pos_offline_orders_');
    OrderSqlite.directoryOverride = tempDir.path;
    OrderSqlite.instance.skipDbOpenForTest = false;
    await OrderSqlite.instance.close();

    SharedPreferences.setMockInitialValues({
      'auth_token': 'test-token',
      'active_location_id': 2,
      'app_mode': 'online',
      'user_json': jsonEncode({
        'id': 1,
        'business_id': '686',
        'username': 'waiter1',
        'email': 'w@test.com',
        'phone': '9999999999',
        'role': 'Staff',
        'company_name': 'Demo',
        'industry': 'Restaurant',
      }),
    });
    await AppModeController.instance.init();
    await AppModeController.instance.setOnlineMode();
  });

  tearDown(() async {
    await OrderSqlite.instance.close();
    FloorTableService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('OrderSqlite v4 persists and reconstructs full Dine-In order across DB close/reopen', () async {
    await OrderSqlite.instance.saveOrderFromMap({
      'id': 501,
      'order_number': 'ORD-501',
      'business_id': '686',
      'location_id': 2,
      'floor_id': 1,
      'floor_name': 'Floor 1',
      'table_id': 2,
      'table_name': 'Table 2',
      'pax': 3,
      'order_type': 'DineIn',
      'order_status': 'KitchenIn',
      'subtotal': 450.0,
      'discount_type': 'fixed',
      'discount_value': 50.0,
      'discount_amount': 50.0,
      'service_charge_amount': 20.0,
      'other_charge_amount': 10.0,
      'tax_percentage': 5.0,
      'tax_amount': 20.0,
      'grand_total': 450.0,
      'payable_amount': 450.0,
      'revision_number': 2,
      'user_id': 7,
      'username': 'Ravi',
      'waiter_name': 'Ravi',
      'customer_id': 42,
      'customer_name': 'Ananya',
      'customer_phone': '9876543210',
      'customer_points': 120,
      'customer_credits': 50.0,
      'kitchen_ticket_status': 'KitchenIn',
      'last_terminal_name': 'Sub Terminal 2',
      'tax_breakdown': [
        {
          'tax_id': 1,
          'tax_name': 'GST 5%',
          'tax_percentage': 5.0,
          'taxable_amount': 400.0,
          'tax_amount': 20.0,
        },
      ],
      'items': [
        {
          'id': 1001,
          'product_id': 10,
          'product_name': 'Orange Juice',
          'quantity': 2,
          'price': 100.0,
          'total': 200.0,
          'notes': 'No ice',
        },
        {
          'id': 1002,
          'product_id': 20,
          'variation_id': 5,
          'variation_label': 'Large',
          'product_name': 'Burger',
          'quantity': 1,
          'price': 150.0,
          'base_price': 120.0,
          'modifiers_total': 30.0,
          'total': 150.0,
          'product_tax_enabled': true,
          'product_tax_name': 'Food GST',
          'product_tax_percentage': 5.0,
          'product_tax_amount': 7.5,
          'tax_breakdown': {
            'tax_scope': 'product',
            'tax_id': 2,
            'tax_name': 'Food GST',
            'tax_percentage': 5.0,
            'taxable_amount': 150.0,
            'tax_amount': 7.5,
          },
          'modifiers': [
            {
              'modifier_set_id': 1,
              'modifier_set_name': 'Extras',
              'modifier_id': 9,
              'modifier_name': 'Extra Cheese',
              'quantity': 1,
              'unit_price': 30.0,
              'total_price': 30.0,
            },
          ],
        },
        {
          'id': 1003,
          'product_id': 30,
          'product_name': 'French Fries',
          'quantity': 1,
          'price': 100.0,
          'total': 100.0,
        },
      ],
    });

    // Simulate closing app / power off & reopening offline
    await OrderSqlite.instance.close();
    await AppModeController.instance.setOfflineMode();

    final restored = await OrderSqlite.instance.getActiveOrderForTable(
      2,
      businessId: '686',
      locationId: 2,
    );

    expect(restored, isNotNull);
    expect(restored!['order_number'], 'ORD-501');
    expect(restored['pax'], 3);
    expect(restored['revision_number'], 2);
    expect(restored['waiter_name'], 'Ravi');
    expect(restored['last_terminal_name'], 'Sub Terminal 2');
    expect(restored['customer_name'], 'Ananya');
    expect(restored['customer_phone'], '9876543210');

    final items = (restored['items'] as List).cast<Map<String, dynamic>>();
    expect(items.length, 3);
    expect(items[0]['product_name'], 'Orange Juice');
    expect(items[0]['quantity'], 2);
    expect(items[0]['notes'], 'No ice');
    expect(items[1]['variation_label'], 'Large');
    expect((items[1]['modifiers'] as List).first['modifier_name'], 'Extra Cheese');
    expect(items[2]['product_name'], 'French Fries');

    expect((restored['charges'] as List).length, 2);
    expect((restored['order_discounts'] as List).length, 1);
    expect((restored['order_taxes'] as List).length, greaterThanOrEqualTo(2));
  });

  test('syncActiveDineInOrders & clearActiveOrdersForTable never wipe pending offline orders', () async {
    await OrderSqlite.instance.saveOrderFromMap({
      'id': 601,
      'order_number': 'ORD-SYNCED',
      'business_id': '686',
      'location_id': 2,
      'table_id': 1,
      'order_type': 'DineIn',
      'order_status': 'KitchenIn',
      'sync_status': 'synced',
      'items': [
        {'product_id': 1, 'product_name': 'Tea', 'quantity': 1, 'price': 20, 'total': 20},
      ],
    });
    await OrderSqlite.instance.saveOrderFromMap({
      'id': -10,
      'order_number': 'OFF-10',
      'business_id': '686',
      'location_id': 2,
      'table_id': 3,
      'order_type': 'DineIn',
      'order_status': 'KitchenIn',
      'sync_status': 'pending',
      'items': [
        {'product_id': 2, 'product_name': 'Coffee', 'quantity': 1, 'price': 50, 'total': 50},
      ],
    });

    await OrderSqlite.instance.syncActiveDineInOrders(
      const [],
      businessId: '686',
      locationId: 2,
    );
    await OrderSqlite.instance.clearActiveOrdersForTable(3, businessId: '686');

    final cleared = await OrderSqlite.instance.getActiveOrderForTable(1, businessId: '686', locationId: 2);
    final preserved = await OrderSqlite.instance.getActiveOrderForTable(3, businessId: '686', locationId: 2);
    expect(cleared, isNull);
    expect(preserved, isNotNull);
    expect(preserved!['order_number'], 'OFF-10');
  });

  test('FloorTableService requests include_active_orders=1 and parses active_orders', () async {
    Uri? capturedUri;
    FloorTableService.instance.client = MockClient((req) async {
      capturedUri = req.url;
      return http.Response(
        jsonEncode({
          'success': true,
          'business_id': '686',
          'floors': [
            {
              'id': 1,
              'name': 'Floor 1',
              'table_count': 1,
              'tables': [
                {
                  'id': 2,
                  'floor_id': 1,
                  'table_name': 'Table 2',
                  'status': 'Reserved',
                  'pax': 2,
                  'has_active_order': true,
                  'active_order_id': 501,
                  'active_order_number': 'ORD-501',
                },
              ],
            },
          ],
          'active_orders': [
            {
              'id': 501,
              'order_number': 'ORD-501',
              'table_id': 2,
              'items': [],
            },
          ],
        }),
        200,
      );
    });

    final res = await FloorTableService.instance.getFloorTableStatuses(
      includeActiveOrders: true,
    );
    expect(res['success'], isTrue);
    expect(capturedUri?.queryParameters['include_active_orders'], '1');
    expect((res['active_orders'] as List).length, 1);
  });

  test('OrderService.placeOrder sends optimistic lock fields and saves 409 ORDER_CONFLICT current_order to SQLite', () async {
    Map<String, dynamic>? capturedBody;
    OrderService.instance.client = MockClient((req) async {
      capturedBody = jsonDecode(req.body) as Map<String, dynamic>;
      return http.Response(
        jsonEncode({
          'success': false,
          'code': 'ORDER_CONFLICT',
          'reason': 'TABLE_ALREADY_OCCUPIED',
          'message': 'Table 1 is already occupied by Sub Terminal 2 (Order #ORD-900).',
          'current_order': {
            'id': 900,
            'order_number': 'ORD-900',
            'business_id': '686',
            'location_id': 2,
            'table_id': 1,
            'order_type': 'DineIn',
            'order_status': 'KitchenIn',
            'revision_number': 1,
            'last_terminal_name': 'Sub Terminal 2',
            'items': [
              {'product_id': 10, 'product_name': 'Burger', 'quantity': 2, 'price': 150, 'total': 300},
            ],
          },
        }),
        409,
      );
    });

    final res = await OrderService.instance.placeOrder(
      businessId: '686',
      items: [
        {'product_id': 20, 'product_name': 'Fries', 'quantity': 1, 'price': 100, 'total': 100},
      ],
      subtotal: 100,
      discountType: 'none',
      discountValue: 0,
      discountAmount: 0,
      taxPercentage: 0,
      taxAmount: 0,
      grandTotal: 100,
      orderStatus: OrderService.statusKitchenIn,
      orderType: OrderService.typeDineIn,
      tableId: 1,
      tableName: 'Table 1',
      expectedOrderId: null,
      expectedRevisionNumber: 0,
    );

    expect(capturedBody?['expected_revision_number'], 0);
    expect(res['success'], isFalse);
    expect(res['code'], 'ORDER_CONFLICT');
    expect(res['current_order'], isNotNull);

    final cached = await OrderSqlite.instance.getActiveOrderForTable(
      1,
      businessId: '686',
      locationId: 2,
    );
    expect(cached, isNotNull);
    expect(cached!['order_number'], 'ORD-900');
    expect((cached['items'] as List).first['product_name'], 'Burger');
  });
}
