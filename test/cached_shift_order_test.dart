import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/cash_shift_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

const _user = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Biz',
  username: 'admin',
  email: 'admin@test.com',
  phone: '1234567890',
  industry: 'Restaurant',
  role: 'Admin',
);

const _terminal = TerminalModel(
  id: 1,
  businessId: '100',
  terminalName: 'Front POS',
  terminalCode: 'POS-01',
  terminalType: 'Primary',
  status: 'Active',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'test-token',
      AppConstants.prefUser: _user.toJsonString(),
      AppConstants.prefTerminal: _terminal.toJsonString(),
    });
    await TerminalService.instance.loadStoredTerminal();
    CashFloatService.instance.currentShift.value = null;
    CashFloatService.instance.isOpen.value = false;
  });

  tearDown(() {
    OrderService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    CashFloatService.instance.currentShift.value = null;
    CashFloatService.instance.isOpen.value = false;
  });

  group('Cached Shift ID Storage & Propagation', () {
    test('SettingsService setLocalShiftId persists and getLastSyncedShiftId retrieves correctly', () async {
      // 1. Initial should be null
      expect(await SettingsService.instance.getLastSyncedShiftId(), isNull);

      // 2. Set to 555
      await SettingsService.instance.setLocalShiftId(555);
      expect(await SettingsService.instance.getLastSyncedShiftId(), equals(555));

      // 3. Clear (null)
      await SettingsService.instance.setLocalShiftId(null);
      expect(await SettingsService.instance.getLastSyncedShiftId(), isNull);
    });

    test('OrderService.placeOrder includes cached shift_id in request payload', () async {
      await SettingsService.instance.setLocalShiftId(777);

      Map<String, dynamic>? interceptedBody;
      OrderService.instance.client = MockClient((request) async {
        if (request.url.path.contains('/api/orders') && request.method == 'POST') {
          interceptedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'order': {
                'id': 101,
                'business_id': '100',
                'order_number': 'ORD-101',
                'cash_shift_id': 777,
                'order_status': 'KitchenIn',
                'subtotal': 100.0,
                'total': 100.0,
              },
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"error":"not found"}', 404);
      });

      final result = await OrderService.instance.placeOrder(
        items: [
          {
            'product_id': 1,
            'item_name': 'Test Item',
            'unit_price': 100.0,
            'quantity': 1,
            'subtotal': 100.0,
            'total': 100.0,
          }
        ],
        subtotal: 100.0,
        discountType: 'fixed',
        discountValue: 0.0,
        discountAmount: 0.0,
        taxPercentage: 0.0,
        taxAmount: 0.0,
        grandTotal: 100.0,
        orderType: 'DineIn',
      );

      expect(result['success'], isTrue);
      expect(interceptedBody, isNotNull);
      expect(interceptedBody!['shift_id'], equals(777),
          reason: 'Order request body must include cached shift_id');
    });

    test('OrderService.updateOrderStatus includes cached shift_id when completing order', () async {
      await SettingsService.instance.setLocalShiftId(888);

      Map<String, dynamic>? interceptedBody;
      OrderService.instance.client = MockClient((request) async {
        if (request.url.path.contains('/api/orders/101/status') && request.method == 'PUT') {
          interceptedBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Order updated successfully',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"error":"not found"}', 404);
      });

      final res = await OrderService.instance.updateOrderStatus(
        101,
        OrderService.statusCompleted,
        paymentMethod: 'Card',
      );

      expect(res['success'], isTrue);
      expect(interceptedBody, isNotNull);
      expect(interceptedBody!['shift_id'], equals(888),
          reason: 'Status update request must include cached shift_id for payment/completion');
      expect(interceptedBody!['payment_method'], equals('Card'));
    });

    test('CashFloatService.closeShift clears locally cached shift ID', () async {
      await SettingsService.instance.setLocalShiftId(999);
      expect(await SettingsService.instance.getLastSyncedShiftId(), equals(999));

      CashFloatService.instance.currentShift.value = CashShiftModel(
        id: 999,
        shiftNumber: 'SHIFT-999',
        businessId: '100',
        terminalId: 1,
        terminalName: 'Front POS',
        terminalType: 'Primary',
        openedByUserId: 1,
        openedByUsername: 'admin',
        openedAt: DateTime.now(),
        openingFloat: 100.0,
        expectedCash: 100.0,
        status: 'Open',
      );
      CashFloatService.instance.isOpen.value = true;

      CashFloatService.instance.client = MockClient((request) async {
        if (request.url.path.contains('/api/cash-float/close')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'message': 'Shift closed successfully',
              'shift': {'id': 999, 'status': 'Closed'},
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"error":"not found"}', 404);
      });

      final closeRes = await CashFloatService.instance.closeShift(
        actualCash: 100.0,
        printZReport: false,
      );

      expect(closeRes['success'], isTrue);
      expect(await SettingsService.instance.getLastSyncedShiftId(), isNull,
          reason: 'Cached shift ID must be removed after register is closed');
    });
  });
}
