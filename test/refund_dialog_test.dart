import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/screens/sales_history_screen.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/utils/api_error_helper.dart';
import 'package:flutter_frontend/widgets/api_error_toaster.dart';
import 'package:flutter_frontend/widgets/app_dropdown.dart';
import 'package:flutter_frontend/widgets/receipt_preview_dialog.dart';
import 'package:flutter_frontend/widgets/refund_dialog.dart';

const _testUser = UserModel(
  id: 19,
  businessId: '988',
  companyName: 'Test Restaurant',
  username: 'santhosh',
  email: 'santhosh@test.com',
  phone: '9999999999',
  industry: 'Restaurant',
  role: 'Admin',
);

const _testTerminal = TerminalModel(
  id: 3,
  businessId: '988',
  terminalName: 'Primary Counter',
  terminalCode: '10001',
  terminalType: 'Primary',
  status: 'Active',
  printReceipt: false,
);

ThemeData _realAppDarkTheme() {
  return ThemeData.dark().copyWith(
    scaffoldBackgroundColor: AppConstants.backgroundDark,
    colorScheme: const ColorScheme.dark(
      primary: AppConstants.primary,
      secondary: AppConstants.accent,
      surface: AppConstants.surfaceDark,
      error: AppConstants.error,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AppConstants.inputFill,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppConstants.borderColor),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppConstants.borderColor),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppConstants.primary, width: 2),
      ),
    ),
  );
}

void _assertNoException(WidgetTester tester, String stage) {
  final err = tester.takeException();
  if (err != null) {
    if (err is FlutterError) {
      fail(
        'Unexpected Flutter exception at [$stage]:\n'
        '${err.diagnostics.map((d) => d.toStringDeep()).join('\n')}',
      );
    }
    fail('Unexpected Flutter exception at [$stage]: $err');
  }
}

Future<void> _setupTestState({
  required MockClient client,
  bool registerOpen = true,
}) async {
  SharedPreferences.setMockInitialValues({
    AppConstants.prefToken: 'test-jwt-token',
    AppConstants.prefUser: jsonEncode(_testUser.toJson()),
    AppConstants.prefTerminal: jsonEncode(_testTerminal.toJson()),
  });
  PrinterService.instance.resetMigrationCache();
  SettingsService.setMockSqliteDb(null);
  await TerminalService.instance.loadStoredTerminal();
  CashFloatService.instance.isOpen.value = registerOpen;
  CashFloatService.instance.client = client;
  TerminalService.instance.client = client;
  OrderService.instance.client = client;
  SettingsService.instance.client = client;
}

MockClient _buildRefundMockClient({
  bool failRefundableLoad = false,
  List<Map<String, dynamic>>? recordedRefundPosts,
  Map<String, String>? recordedPostHeaders,
}) {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.endsWith('/api/payment-methods')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'payment_methods': [
            {
              'id': 1,
              'name': 'Cash',
              'code': 'cash',
              'is_enabled': 1,
              'available_in': 'Both',
            },
            {
              'id': 2,
              'name': 'UPI / QR Pay',
              'code': 'upi',
              'is_enabled': 1,
              'available_in': 'Both',
            },
            {
              'id': 3,
              'name': 'Credit / Debit Card',
              'code': 'card',
              'is_enabled': 1,
              'available_in': 'POS',
            },
          ],
        }),
        200,
      );
    }

    if (path.endsWith('/api/orders/stats')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'stats': {'all': 1, 'completed': 1, 'pending': 0, 'cancelled': 0},
        }),
        200,
      );
    }

    if (path == '/api/orders') {
      return http.Response(
        jsonEncode({
          'success': true,
          'orders': [
            {
              'id': 501,
              'order_number': 'ORD-501501',
              'order_type': 'DineIn',
              'table_name': 'Table 2',
              'floor_name': 'Main Hall',
              'order_status': 'Completed',
              'refund_status': 'No Refund',
              'total_refunded_amount': '0.00',
              'subtotal': '500.00',
              'discount_amount': '0.00',
              'tax_percentage': '5.00',
              'tax_amount': '25.00',
              'grand_total': '525.00',
              'payment_method': 'Cash',
              'created_at': '2026-11-10T10:15:00.000Z',
              'items': [
                {
                  'id': 91,
                  'product_id': 10,
                  'product_name': 'Margherita Pizza',
                  'quantity': 2,
                  'refunded_quantity': 0,
                  'price': '250.00',
                  'total': '500.00',
                },
              ],
            },
          ],
          'pagination': {'page': 1, 'totalPages': 1, 'total': 1, 'limit': 40},
        }),
        200,
      );
    }

    if (path == '/api/orders/501') {
      return http.Response(
        jsonEncode({
          'success': true,
          'order': {
            'id': 501,
            'order_number': 'ORD-501501',
            'order_type': 'DineIn',
            'table_name': 'Table 2',
            'floor_name': 'Main Hall',
            'order_status': 'Completed',
            'refund_status': 'No Refund',
            'total_refunded_amount': '0.00',
            'subtotal': '500.00',
            'discount_amount': '0.00',
            'tax_percentage': '5.00',
            'tax_amount': '25.00',
            'grand_total': '525.00',
            'payment_method': 'Cash',
            'created_at': '2026-11-10T10:15:00.000Z',
            'items': [
              {
                'id': 91,
                'product_id': 10,
                'product_name': 'Margherita Pizza',
                'quantity': 2,
                'refunded_quantity': 0,
                'price': '250.00',
                'total': '500.00',
              },
            ],
          },
        }),
        200,
      );
    }

    if (path == '/api/orders/501/refundable') {
      if (failRefundableLoad) {
        return http.Response(
          jsonEncode({
            'success': false,
            'message': 'Order cannot be loaded right now.',
          }),
          500,
        );
      }
      return http.Response(
        jsonEncode({
          'success': true,
          'order': {
            'id': 501,
            'order_number': 'ORD-501501',
            'subtotal': '500.00',
            'discount_amount': '0.00',
            'tax_percentage': '5.00',
            'tax_amount': '25.00',
            'grand_total': 525.0,
            'refunded_subtotal': '0.00',
            'refunded_discount_amount': '0.00',
            'refunded_tax_amount': '0.00',
            'total_refunded_amount': 0.0,
            'remaining_refundable_amount': 525.0,
            'refund_status': 'No Refund',
            'payment_method': 'Cash',
            'items': [
              {
                'id': 91,
                'order_id': 501,
                'product_id': 10,
                'product_name': 'Margherita Pizza\n+ Extra Cheese',
                'quantity': 2,
                'refunded_quantity': 0,
                'remaining_quantity': 2,
                'price': '250.00',
                'total': '500.00',
              },
              {
                'id': 92,
                'order_id': 501,
                'product_id': 11,
                'product_name': 'Masala Lemonade',
                'quantity': 1,
                'refunded_quantity': 1,
                'remaining_quantity': 0,
                'price': '80.00',
                'total': '80.00',
              },
            ],
            'previous_refunds': [],
          },
        }),
        200,
      );
    }

    if (path == '/api/orders/501/refund') {
      if (recordedPostHeaders != null) {
        recordedPostHeaders
          ..clear()
          ..addAll(request.headers);
      }
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      recordedRefundPosts?.add(body);
      return http.Response(
        jsonEncode({
          'success': true,
          'message': '${body['refund_type']} refund processed successfully.',
          'refund': {
            'id': 77,
            'refund_number': 'RFND-ORD-501501-1',
            'order_id': 501,
            'order_number': 'ORD-501501',
            'refund_type': body['refund_type'],
            'refund_total_amount': 262.50,
            'refund_reason': body['refund_reason'],
            'refund_payment_method': body['refund_payment_method'],
            'items': [
              {
                'order_item_id': 91,
                'product_name': 'Margherita Pizza',
                'refund_quantity': 1,
                'item_net_refund': 262.50,
              },
            ],
          },
        }),
        201,
      );
    }

    if (path == '/api/orders/501/refunds') {
      return http.Response(
        jsonEncode({'success': true, 'refunds': []}),
        200,
      );
    }

    if (path.endsWith('/api/cash-float/status')) {
      return http.Response(
        jsonEncode({'success': true, 'isOpen': true, 'activeShift': null}),
        200,
      );
    }

    return http.Response(jsonEncode({'success': true}), 200);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    CashFloatService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
  });

  test('OrderService.processRefund sends Content-Type application/json and Authorization headers', () async {
    final recordedPosts = <Map<String, dynamic>>[];
    final recordedHeaders = <String, String>{};
    final client = _buildRefundMockClient(
      recordedRefundPosts: recordedPosts,
      recordedPostHeaders: recordedHeaders,
    );
    await _setupTestState(client: client);

    final res = await OrderService.instance.processRefund(
      orderId: 501,
      refundType: 'Partial',
      items: const [
        {'order_item_id': 91, 'refund_quantity': 1},
      ],
      refundReason: 'Wrong Item Served',
      refundPaymentMethod: 'UPI / QR Pay',
      notes: 'Customer wanted spicy crust',
    );

    expect(res['success'], isTrue);
    expect(recordedPosts, hasLength(1));

    // Content-Type header must be lowercase-matched in http package headers map
    final normalizedHeaders = {
      for (final e in recordedHeaders.entries) e.key.toLowerCase(): e.value,
    };
    expect(normalizedHeaders['content-type'], contains('application/json'));
    expect(normalizedHeaders['authorization'], equals('Bearer test-jwt-token'));
    expect(recordedPosts.first['refund_type'], equals('Partial'));
    expect(recordedPosts.first['terminal_id'], equals(3));
    expect(recordedPosts.first['refund_payment_method'], equals('UPI / QR Pay'));
    expect(recordedPosts.first['notes'], equals('Customer wanted spicy crust'));
  });

  for (final size in const [
    Size(1024, 768),
    Size(1280, 800),
    Size(1400, 900),
  ]) {
    testWidgets(
      'RefundDialog & Confirm Refund render cleanly with AppDropdown and light Staff Notes at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final recordedPosts = <Map<String, dynamic>>[];
        final recordedHeaders = <String, String>{};
        final client = _buildRefundMockClient(
          recordedRefundPosts: recordedPosts,
          recordedPostHeaders: recordedHeaders,
        );
        await _setupTestState(client: client, registerOpen: true);

        Map<String, dynamic>? dialogResult;

        await tester.pumpWidget(
          MaterialApp(
            theme: _realAppDarkTheme(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () async {
                      dialogResult = await showRefundDialog(
                        context,
                        rawOrder: const {
                          'id': 501,
                          'order_number': 'ORD-501501',
                          'payment_method': 'Cash',
                        },
                      );
                    },
                    child: const Text('Open Refund'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Refund'));
        await tester.pumpAndSettle();
        _assertNoException(tester, 'open RefundDialog at $size');

        // Both Refund Reason and Return Method use styled AppDropdown, not native DropdownButton.
        expect(find.byType(DropdownButton<String>), findsNothing);
        expect(find.byType(AppDropdown<String>), findsNWidgets(2));
        expect(find.text('REFUND REASON *'), findsOneWidget);
        expect(find.text('RETURN METHOD *'), findsOneWidget);

        // Staff Note TextField must use explicit light background & dark text, never dark AppConstants.inputFill.
        final notesFinder = find.byKey(const ValueKey('refund_notes_field'));
        expect(notesFinder, findsOneWidget);
        final notesField = tester.widget<TextField>(notesFinder);
        expect(notesField.decoration?.filled, isTrue);
        expect(notesField.decoration?.fillColor, isNotNull);
        expect(notesField.decoration?.fillColor, isNot(equals(AppConstants.inputFill)));
        expect(notesField.style?.color, equals(AppConstants.posTextDark));

        await tester.enterText(notesFinder, 'Customer reported item was cold');
        await tester.pumpAndSettle();

        // Increment quantity of Margherita Pizza by 1.
        await tester.tap(find.byIcon(Icons.add_rounded).first);
        await tester.pumpAndSettle();

        // Change Refund Reason via styled AppDropdown popup.
        await tester.tap(find.byKey(const ValueKey('refund_reason_dropdown')));
        await tester.pumpAndSettle();
        _assertNoException(tester, 'open Refund Reason AppDropdown at $size');
        expect(find.text('Wrong Item Served'), findsOneWidget);
        await tester.tap(find.text('Wrong Item Served').last);
        await tester.pumpAndSettle();

        // Change Return Method via styled AppDropdown popup.
        await tester.tap(find.byKey(const ValueKey('return_method_dropdown')));
        await tester.pumpAndSettle();
        _assertNoException(tester, 'open Return Method AppDropdown at $size');
        expect(find.text('UPI / QR Pay'), findsOneWidget);
        await tester.tap(find.text('UPI / QR Pay').last);
        await tester.pumpAndSettle();

        // Open Confirm Refund popup.
        final submitFinder = find.textContaining('Process Refund');
        await tester.ensureVisible(submitFinder.last);
        await tester.tap(submitFinder.last);
        await tester.pumpAndSettle();
        _assertNoException(tester, 'open Confirm Refund dialog at $size');

        // Verify Confirm Refund structured UI details.
        expect(find.byKey(const ValueKey('confirm_refund_dialog')), findsOneWidget);
        expect(find.text('Confirm Refund'), findsOneWidget);
        expect(find.textContaining('Order #ORD-501501'), findsOneWidget);
        expect(find.text('TOTAL REFUND AMOUNT'), findsOneWidget);
        expect(find.text('Return Method'), findsOneWidget);
        expect(find.text('Refund Reason'), findsOneWidget);
        expect(find.text('Staff Notes'), findsOneWidget);
        expect(find.text('Customer reported item was cold'), findsAtLeastNWidgets(1));

        // Confirm refund submission.
        await tester.tap(find.text('Yes, Process Refund'));
        await tester.pumpAndSettle();
        _assertNoException(tester, 'submit Confirm Refund at $size');

        expect(recordedPosts, hasLength(1));
        expect(recordedPosts.first['refund_type'], equals('Partial'));
        expect(recordedPosts.first['refund_reason'], equals('Wrong Item Served'));
        expect(recordedPosts.first['refund_payment_method'], equals('UPI / QR Pay'));
        expect(recordedPosts.first['notes'], equals('Customer reported item was cold'));
        expect(recordedPosts.first['terminal_id'], equals(3));

        final normalizedHeaders = {
          for (final e in recordedHeaders.entries) e.key.toLowerCase(): e.value,
        };
        expect(normalizedHeaders['content-type'], contains('application/json'));
        expect(dialogResult?['success'], isTrue);
      },
    );
  }

  testWidgets('SalesHistoryScreen Refund button opens RefundDialog cleanly without TypeError', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final recordedPosts = <Map<String, dynamic>>[];
    final client = _buildRefundMockClient(recordedRefundPosts: recordedPosts);
    await _setupTestState(client: client, registerOpen: true);

    await tester.pumpWidget(
      MaterialApp(
        theme: _realAppDarkTheme(),
        home: const Scaffold(
          body: SalesHistoryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    _assertNoException(tester, 'render SalesHistoryScreen');

    // Open Order Details modal.
    await tester.tap(find.text('#ORD-501501'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'open Order Details modal');

    expect(find.text('Refund'), findsOneWidget);
    await tester.tap(find.text('Refund'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'tap Refund button');

    // Switch to Full Refund and submit.
    await tester.tap(find.text('Full Refund'));
    await tester.pumpAndSettle();
    final submitBtn = find.textContaining('Process Refund (');
    await tester.ensureVisible(submitBtn);
    await tester.tap(submitBtn);
    await tester.pumpAndSettle();
    _assertNoException(tester, 'open Confirm Refund for Full Refund');

    // Cash drawer notice appears when Cash is selected as return method.
    expect(
      find.textContaining('deducted from the active cash register drawer balance'),
      findsOneWidget,
    );

    await tester.tap(find.text('Yes, Process Refund'));
    await tester.pumpAndSettle();
    _assertNoException(tester, 'complete Full Refund');

    expect(recordedPosts, hasLength(1));
    expect(recordedPosts.first['refund_type'], equals('Full'));

    // Dismiss the print prompt if open cleanly.
    if (find.text('Skip').evaluate().isNotEmpty) {
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('RefundDialog error state shows dark readable text and Close + Retry buttons', (tester) async {
    ApiErrorToaster.resetForTest();
    addTearDown(ApiErrorToaster.resetForTest);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final client = _buildRefundMockClient(failRefundableLoad: true);
    await _setupTestState(client: client);

    await tester.pumpWidget(
      MaterialApp(
        theme: _realAppDarkTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () {
                  showRefundDialog(
                    context,
                    rawOrder: const {'id': 501, 'order_number': 'ORD-501501'},
                  );
                },
                child: const Text('Open Refund'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Refund'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('api_error_toaster')), findsOneWidget);
    final errFinder = find.descendant(
      of: find.byType(Dialog),
      matching: find.text(ApiErrorHelper.standardErrorMessage),
    );
    expect(errFinder, findsOneWidget);
    final errWidget = tester.widget<Text>(errFinder);
    expect(errWidget.style?.color, equals(AppConstants.posTextDark));
    expect(find.text('Close'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(errFinder, findsNothing);
  });

  group('Refunded Product Display in Order Receipt & Sales History', () {
    const samplePartiallyRefundedOrder = <String, dynamic>{
      'id': 4708,
      'order_number': 'ORD-580841',
      'order_type': 'DineIn',
      'table_name': 'Table 2',
      'floor_name': 'Main Hall',
      'order_status': 'Completed',
      'refund_status': 'Partially Refunded',
      'subtotal': '147.27',
      'discount_amount': '0.00',
      'tax_percentage': '10.00',
      'tax_amount': '14.73',
      'grand_total': '162.00',
      'total_refunded_amount': '54.00',
      'payment_method': 'Cash',
      'created_at': '2026-11-10T10:15:00.000Z',
      'items': [
        {
          'id': 1001,
          'product_id': 202,
          'product_name': 'Product 2',
          'quantity': 9,
          'refunded_quantity': 3,
          'price': '12.02',
          'total': '108.18',
        },
        {
          'id': 1002,
          'product_id': 203,
          'product_name': 'Product 3',
          'quantity': 3,
          'refunded_quantity': 1,
          'price': '13.03',
          'total': '39.09',
        },
      ],
    };

    MockClient buildPartiallyRefundedHistoryClient() {
      return MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/api/orders/stats')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'stats': {'all': 1, 'completed': 1, 'pending': 0, 'cancelled': 0},
            }),
            200,
          );
        }
        if (path == '/api/orders') {
          return http.Response(
            jsonEncode({
              'success': true,
              'orders': [samplePartiallyRefundedOrder],
              'pagination': {'page': 1, 'totalPages': 1, 'total': 1, 'limit': 40},
            }),
            200,
          );
        }
        if (path == '/api/orders/4708') {
          return http.Response(
            jsonEncode({
              'success': true,
              'order': samplePartiallyRefundedOrder,
            }),
            200,
          );
        }
        if (path.endsWith('/api/payment-methods')) {
          return http.Response(
            jsonEncode({'success': true, 'payment_methods': []}),
            200,
          );
        }
        return http.Response(jsonEncode({'success': true}), 200);
      });
    }

    test('ReceiptData.partitionItemsForDisplay places all (Refunded) lines below all non-refunded lines', () {
      final order = ReceiptOrder.fromOrderMap(samplePartiallyRefundedOrder);
      expect(order.total, equals(162.00));
      expect(order.totalRefundedAmount, equals(54.00));
      expect(order.hasRefund, isTrue);
      expect(order.netAmount, equals(108.00));
      expect(order.refundStatus, equals('Partially Refunded'));

      final display = ReceiptData.partitionRawItemsForDisplay(
        samplePartiallyRefundedOrder['items'] as List<dynamic>,
      );

      expect(display, hasLength(4));
      expect(display[0].name, equals('Product 2'));
      expect(display[0].quantity, equals(6));
      expect(display[0].lineTotal, equals(72.12));
      expect(display[0].isRefunded, isFalse);

      expect(display[1].name, equals('Product 3'));
      expect(display[1].quantity, equals(2));
      expect(display[1].lineTotal, equals(26.06));
      expect(display[1].isRefunded, isFalse);

      expect(display[2].name, equals('Product 2'));
      expect(display[2].quantity, equals(3));
      expect(display[2].lineTotal, equals(36.06));
      expect(display[2].isRefunded, isTrue);

      expect(display[3].name, equals('Product 3'));
      expect(display[3].quantity, equals(1));
      expect(display[3].lineTotal, equals(13.03));
      expect(display[3].isRefunded, isTrue);

      // Mixed order: untouched + partially refunded + fully refunded.
      final mixed = ReceiptData.partitionRawItemsForDisplay(const [
        {'id': 1, 'product_name': 'Cola', 'quantity': 2, 'refunded_quantity': 0, 'price': 40.0},
        {'id': 2, 'product_name': 'Pizza', 'quantity': 3, 'refunded_quantity': 1, 'price': 200.0},
        {'id': 3, 'product_name': 'Fries', 'quantity': 2, 'refunded_quantity': 2, 'price': 80.0},
      ]);

      expect(mixed, hasLength(4));
      expect(mixed.map((e) => '${e.name}:${e.quantity}:${e.isRefunded}').toList(), equals([
        'Cola:2:false',
        'Pizza:2:false',
        'Pizza:1:true',
        'Fries:2:true',
      ]));
    });

    test('buildReceiptBuffer prints non-refunded items above (Refunded) items and includes Refunded Amount in summary', () async {
      final order = ReceiptOrder.fromOrderMap(samplePartiallyRefundedOrder);
      final items = ReceiptData.itemsFromOrderMap(samplePartiallyRefundedOrder);

      final Uint8List bytes80 = await buildReceiptBuffer(ReceiptData(
        businessName: 'Test Kitchen',
        paperSize: PaperSize.mm80,
        order: order,
        items: items,
      ));
      final text80 = utf8.decode(bytes80, allowMalformed: true);

      final idxProd2Active = text80.indexOf('6x   Product 2');
      final idxProd3Active = text80.indexOf('2x   Product 3');
      final idxProd2Refund = text80.indexOf('3x   Product 2 (Refunded)');
      final idxProd3Refund = text80.indexOf('1x   Product 3 (Refunded)');

      expect(idxProd2Active, greaterThan(0));
      expect(idxProd3Active, greaterThan(idxProd2Active));
      expect(idxProd2Refund, greaterThan(idxProd3Active));
      expect(idxProd3Refund, greaterThan(idxProd2Refund));

      expect(text80, contains('Rs 72.12'));
      expect(text80, contains('Rs 26.06'));
      expect(text80, contains('Rs 36.06'));
      expect(text80, contains('Rs 13.03'));
      expect(text80, contains('Refunded Amount'));
      expect(text80, contains('- Rs 54.00'));
      expect(text80, contains('Net Amount'));
      expect(text80, contains('Rs 108.00'));

      // 58mm roll wraps (Refunded) cleanly onto an indented second line when name+label exceeds 18 chars.
      final Uint8List bytes58 = await buildReceiptBuffer(ReceiptData(
        businessName: 'Test Kitchen',
        paperSize: PaperSize.mm58,
        order: const ReceiptOrder(
          orderNumber: 'ORD-58MM',
          subtotal: 300.0,
          total: 300.0,
          totalRefundedAmount: 150.0,
        ),
        items: const [
          ReceiptItem(
            cartItemId: 1,
            name: 'Paneer Butter Masala',
            quantity: 2,
            refundedQuantity: 1,
            lineTotal: 300.0,
          ),
        ],
      ));
      final text58 = utf8.decode(bytes58, allowMalformed: true);
      expect(text58, contains('1x   Paneer Butter Masa'));
      expect(text58, contains('     (Refunded)'));
      expect(text58, contains('Refunded Amount'));
      expect(text58, contains('- Rs 150.00'));
      expect(text58, contains('Net Amount'));

      // Kitchen tickets never print Refunded Amount or customer refund summary.
      final Uint8List kitchenBytes = await buildReceiptBuffer(ReceiptData(
        businessName: 'Test Kitchen',
        paperSize: PaperSize.mm80,
        document: PrintDocument.kitchenTicket,
        order: order,
        items: items,
      ));
      final kitchenText = utf8.decode(kitchenBytes, allowMalformed: true);
      expect(kitchenText, isNot(contains('Refunded Amount')));
      expect(kitchenText, isNot(contains('(Refunded)')));
    });

    for (final size in const [Size(1024, 768), Size(1280, 800)]) {
      testWidgets(
        'ReceiptPreviewDialog renders non-refunded items above (Refunded) items and Refunded Amount at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          SharedPreferences.setMockInitialValues({});
          PrinterService.instance.resetMigrationCache();

          final order = ReceiptOrder.fromOrderMap(samplePartiallyRefundedOrder);
          final items = ReceiptData.itemsFromOrderMap(samplePartiallyRefundedOrder);

          await tester.pumpWidget(
            MaterialApp(
              theme: _realAppDarkTheme(),
              home: Scaffold(
                body: Center(
                  child: ReceiptPreviewDialog(
                    businessName: 'Test Kitchen',
                    order: order,
                    items: items,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          _assertNoException(tester, 'render ReceiptPreviewDialog at $size');

          expect(find.text('6×'), findsOneWidget);
          expect(find.text('2×'), findsOneWidget);
          expect(find.text('3×'), findsOneWidget);
          expect(find.text('1×'), findsOneWidget);
          expect(find.text('Product 2'), findsOneWidget);
          expect(find.text('Product 3'), findsOneWidget);
          expect(find.text('Product 2 (Refunded)'), findsOneWidget);
          expect(find.text('Product 3 (Refunded)'), findsOneWidget);

          final prod2Y = tester.getTopLeft(find.text('Product 2')).dy;
          final prod3Y = tester.getTopLeft(find.text('Product 3')).dy;
          final prod2RefY = tester.getTopLeft(find.text('Product 2 (Refunded)')).dy;
          final prod3RefY = tester.getTopLeft(find.text('Product 3 (Refunded)')).dy;

          expect(prod2Y, lessThan(prod3Y));
          expect(prod3Y, lessThan(prod2RefY));
          expect(prod2RefY, lessThan(prod3RefY));

          final refText = tester.widget<Text>(find.text('Product 2 (Refunded)'));
          expect(refText.style?.color, equals(const Color(0xFFB45309)));

          expect(find.text('Refunded Amount'), findsOneWidget);
          expect(find.text('− ₹54.00'), findsOneWidget);
          expect(find.text('Net Amount'), findsOneWidget);
          expect(find.text('₹108.00'), findsOneWidget);
        },
      );

      testWidgets(
        'SalesHistoryScreen Order Details modal displays non-refunded items above (Refunded) items and Refunded Amount at ${size.width.toInt()}x${size.height.toInt()}',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
          });

          final client = buildPartiallyRefundedHistoryClient();
          await _setupTestState(client: client, registerOpen: true);

          await tester.pumpWidget(
            MaterialApp(
              theme: _realAppDarkTheme(),
              home: const Scaffold(
                body: SalesHistoryScreen(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          _assertNoException(tester, 'render SalesHistoryScreen (partial refund) at $size');

          await tester.tap(find.text('#ORD-580841'));
          await tester.pumpAndSettle();
          _assertNoException(tester, 'open Order Details modal (partial refund) at $size');

          expect(find.text('Order Details — #ORD-580841'), findsOneWidget);
          expect(find.text('Product 2'), findsOneWidget);
          expect(find.text('Product 3'), findsOneWidget);
          expect(find.text('Product 2 (Refunded)'), findsOneWidget);
          expect(find.text('Product 3 (Refunded)'), findsOneWidget);

          expect(find.text('x6'), findsOneWidget);
          expect(find.text('₹72.12'), findsOneWidget);
          expect(find.text('x2'), findsOneWidget);
          expect(find.text('₹26.06'), findsOneWidget);
          expect(find.text('x3'), findsOneWidget);
          expect(find.text('₹36.06'), findsOneWidget);
          expect(find.text('x1'), findsOneWidget);
          expect(find.text('₹13.03'), findsOneWidget);

          final prod2Y = tester.getTopLeft(find.text('Product 2')).dy;
          final prod3Y = tester.getTopLeft(find.text('Product 3')).dy;
          final prod2RefY = tester.getTopLeft(find.text('Product 2 (Refunded)')).dy;
          final prod3RefY = tester.getTopLeft(find.text('Product 3 (Refunded)')).dy;

          expect(prod2Y, lessThan(prod3Y));
          expect(prod3Y, lessThan(prod2RefY));
          expect(prod2RefY, lessThan(prod3RefY));

          final refText = tester.widget<Text>(find.text('Product 2 (Refunded)'));
          expect(refText.style?.color, equals(const Color(0xFFB45309)));

          expect(find.text('Refunded Amount'), findsOneWidget);
          expect(find.text('- ₹54.00'), findsOneWidget);
          expect(find.text('Net Amount:'), findsOneWidget);
          expect(find.text('₹108.00'), findsOneWidget);
        },
      );
    }
  });
}
