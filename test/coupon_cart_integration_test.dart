import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/floor_table_cache.dart';
import 'package:flutter_frontend/data/floor_table_repository.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/coupon_model.dart';
import 'package:flutter_frontend/models/floor_table_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/dine_in_screen.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/services/barcode_scanner_service.dart';
import 'package:flutter_frontend/services/cash_float_service.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/coupon_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/kitchen_auto_print.dart';
import 'package:flutter_frontend/services/notification_center.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/receipt_auto_print.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/floor_plan_state.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/utils/order_pricing.dart';
import 'package:flutter_frontend/widgets/apply_coupon_dialog.dart';

const _user = UserModel(
  id: 1,
  businessId: '100',
  companyName: 'Test Restaurant',
  username: 'Admin',
  email: 'admin@test.com',
  phone: '1234567890',
  industry: 'Restaurant',
  role: 'Admin',
);

http.Response _json(Map<String, dynamic> body, {int statusCode = 200}) =>
    http.Response(
      jsonEncode(body),
      statusCode,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

class _MockFloorTableRepository extends FloorTableRepository {
  _MockFloorTableRepository() : super.forTesting() {
    cache = InMemoryFloorTableCache();
  }

  @override
  Future<CachedFloorPlan> loadCached(String businessId) async {
    return CachedFloorPlan(
      floors: [FloorModel(id: 1, name: 'Main Hall', tableCount: 2)],
      tables: [
        TableModel(id: 1, floorId: 1, floorName: 'Main Hall', tableName: 'Table 1', status: 'Available'),
        TableModel(id: 2, floorId: 1, floorName: 'Main Hall', tableName: 'Table 2', status: 'Reserved', hasActiveOrder: true, activeOrderId: 888),
      ],
      syncedAt: DateTime.now(),
    );
  }

  @override
  Future<FloorPlanSyncResult> syncAll({required String businessId}) async {
    return FloorPlanSyncResult.success(
      floors: [FloorModel(id: 1, name: 'Main Hall', tableCount: 2)],
      tables: [
        TableModel(id: 1, floorId: 1, floorName: 'Main Hall', tableName: 'Table 1', status: 'Available'),
        TableModel(id: 2, floorId: 1, floorName: 'Main Hall', tableName: 'Table 2', status: 'Reserved', hasActiveOrder: true, activeOrderId: 888),
      ],
      syncedAt: DateTime.now(),
    );
  }

  @override
  Future<void> updateTableLocally({
    required String businessId,
    required int tableId,
    required String status,
    required bool hasActiveOrder,
    int? activeOrderId,
    String? activeOrderNumber,
  }) async {}
}

Map<String, dynamic> _couponJson({
  required int id,
  required String name,
  required String code,
  required String couponType,
  String discountType = 'fixed',
  required double discountValue,
  double minPurchaseAmount = 0.0,
  int minQuantity = 1,
  int totalQuantity = 25,
  int redeemedQuantity = 3,
}) {
  return {
    'id': id,
    'business_id': '100',
    'coupon_name': name,
    'coupon_code': code,
    'coupon_type': couponType,
    'discount_type': discountType,
    'discount_value': discountValue,
    'min_purchase_amount': minPurchaseAmount,
    'min_quantity': minQuantity,
    'total_quantity': totalQuantity,
    'redeemed_quantity': redeemedQuantity,
    'remaining_quantity': totalQuantity - redeemedQuantity,
    'deduction_mode': couponType == 'Discount' ? 'before_gst' : 'after_gst',
    'start_date': '2026-01-01',
    'end_date': '2026-12-31',
    'start_time': '00:00:00',
    'end_time': '23:59:59',
    'status': 'Active',
  };
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 15; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _setupPosEnvironment({
  required MockClient client,
  List<ProductModel>? products,
}) async {
  OrderSqlite.instance.skipDbOpenForTest = true;
  await OrderSqlite.instance.clear();
  SettingsService.setMockSqliteDb(null);
  CouponService.instance.client = client;
  OrderService.instance.client = client;
  ProductService.instance.client = client;
  CategoryService.instance.client = client;
  SettingsService.instance.client = client;
  FloorTableService.instance.client = client;
  CashFloatService.instance.client = client;
  TerminalService.instance.client = client;

  SharedPreferences.setMockInitialValues({
    AppConstants.prefToken: 'test-token',
    AppConstants.prefUser: _user.toJsonString(),
    SettingsService.prefGridColumnsKey: 4,
    SettingsService.prefTaxKey: 5.0,
    SettingsService.prefShowProductImagesKey: true,
  });

  await TerminalService.instance.clearTerminal();
  CashFloatService.instance.currentShift.value = null;
  CashFloatService.instance.isOpen.value = true;

  final catalogProducts = products ??
      [
        ProductModel(
          id: 1,
          name: 'Royal Platter',
          price: 1000.0,
          categoryName: 'Mains',
        ),
        ProductModel(
          id: 2,
          name: 'Small Bowl',
          price: 10.0,
          categoryName: 'Mains',
        ),
        ProductModel(
          id: 3,
          name: 'Pasta Dish',
          price: 100.0,
          categoryName: 'Mains',
        ),
      ];

  final productCache = InMemoryProductCache();
  ProductRepository.instance.cache = productCache;
  ProductCatalog.instance.resolveBusinessId = () async => '100';
  await ProductCatalog.instance.resetForTests();
  await productCache.replaceCatalog(
    businessId: '100',
    categories: [CategoryModel(id: 1, name: 'Mains')],
    products: catalogProducts,
    syncedAt: DateTime.now(),
  );
  await ProductCatalog.instance.ensureLoaded();

  final floorState = FloorPlanState.instance;
  FloorTableRepository.instance.cache = InMemoryFloorTableCache();
  floorState.repository = _MockFloorTableRepository();
  floorState.resolveBusinessId = () async => '100';
  await floorState.resetForTests();
  await floorState.ensureLoaded();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    await KitchenAutoPrint.instance.stop();
    ReceiptAutoPrint.instance.stop();
    await NotificationCenter.instance.stop();
    await BarcodeScannerService.instance.stop();
    await SocketService.instance.disconnect();
    CouponService.instance.client = http.Client();
    OrderService.instance.client = http.Client();
    ProductService.instance.client = http.Client();
    CategoryService.instance.client = http.Client();
    SettingsService.instance.client = http.Client();
    FloorTableService.instance.client = http.Client();
    CashFloatService.instance.client = http.Client();
    TerminalService.instance.client = http.Client();
    await TerminalService.instance.clearTerminal();
    CashFloatService.instance.currentShift.value = null;
    CashFloatService.instance.isOpen.value = false;
  });

  group('OrderService coupon payloads', () {
    test('placeOrder includes coupon_id and uppercase coupon_code when set, omits when null', () async {
      final payloads = <Map<String, dynamic>>[];
      SharedPreferences.setMockInitialValues({AppConstants.prefToken: 't'});
      OrderService.instance.client = MockClient((request) async {
        payloads.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _json({'success': true, 'order_id': 10, 'order_number': 'ORD-10'});
      });

      await OrderService.instance.placeOrder(
        items: const [
          {'product_id': 1, 'product_name': 'Item', 'quantity': 1, 'price': 1000.0},
        ],
        subtotal: 1000.0,
        discountType: 'none',
        discountValue: 0.0,
        discountAmount: 0.0,
        taxPercentage: 5.0,
        taxAmount: 45.0,
        grandTotal: 945.0,
        couponId: 7,
        couponCode: ' diwali100 ',
      );

      await OrderService.instance.placeOrder(
        items: const [
          {'product_id': 1, 'product_name': 'Item', 'quantity': 1, 'price': 100.0},
        ],
        subtotal: 100.0,
        discountType: 'none',
        discountValue: 0.0,
        discountAmount: 0.0,
        taxPercentage: 5.0,
        taxAmount: 5.0,
        grandTotal: 105.0,
      );

      expect(payloads[0]['coupon_id'], 7);
      expect(payloads[0]['coupon_code'], 'DIWALI100');
      expect(payloads[1].containsKey('coupon_id'), isFalse);
      expect(payloads[1].containsKey('coupon_code'), isFalse);
    });

    test('updateOrderStatus sends discount/coupon/remove_coupon only when supplied', () async {
      final payloads = <Map<String, dynamic>>[];
      SharedPreferences.setMockInitialValues({AppConstants.prefToken: 't'});
      OrderService.instance.client = MockClient((request) async {
        payloads.add(jsonDecode(request.body) as Map<String, dynamic>);
        return _json({'success': true});
      });

      await OrderService.instance.updateOrderStatus(55, OrderService.statusCompleted);
      await OrderService.instance.updateOrderStatus(
        55,
        OrderService.statusCompleted,
        paymentMethod: 'Cash',
        discountType: 'fixed',
        discountValue: 10.0,
        couponId: 9,
        couponCode: 'promo15',
      );
      await OrderService.instance.updateOrderStatus(
        55,
        OrderService.statusCompleted,
        paymentMethod: 'Cash',
        discountType: 'none',
        discountValue: 0.0,
        removeCoupon: true,
      );

      expect(payloads[0].containsKey('discount_type'), isFalse);
      expect(payloads[0].containsKey('coupon_id'), isFalse);
      expect(payloads[0].containsKey('remove_coupon'), isFalse);

      expect(payloads[1]['discount_type'], 'fixed');
      expect(payloads[1]['discount_value'], 10.0);
      expect(payloads[1]['coupon_id'], 9);
      expect(payloads[1]['coupon_code'], 'PROMO15');
      expect(payloads[1].containsKey('remove_coupon'), isFalse);

      expect(payloads[2]['remove_coupon'], isTrue);
      expect(payloads[2].containsKey('coupon_id'), isFalse);
    });
  });

  group('ApplyCouponDialog', () {
    testWidgets('lists available coupons, supports manual code apply, and enforces combined normal discount cap',
        (tester) async {
      SharedPreferences.setMockInitialValues({AppConstants.prefToken: 't'});
      final validateRequests = <Map<String, dynamic>>[];

      final discount100 = _couponJson(
        id: 1,
        name: 'Diwali Offer',
        code: 'DIWALI100',
        couponType: 'Discount',
        discountValue: 100.0,
        minPurchaseAmount: 500.0,
        minQuantity: 1,
      );
      final voucher20 = _couponJson(
        id: 2,
        name: 'Cash Voucher',
        code: 'VOUCH20',
        couponType: 'Voucher',
        discountValue: 20.0,
        minPurchaseAmount: 10.0,
        minQuantity: 1,
      );
      final secretPromo = _couponJson(
        id: 3,
        name: 'Secret Promo',
        code: 'SECRET15',
        couponType: 'Promo Code',
        discountValue: 15.0,
        minPurchaseAmount: 20.0,
        minQuantity: 1,
      );

      CouponService.instance.client = MockClient((request) async {
        if (request.url.path.endsWith('/api/coupons/available')) {
          return _json({
            'success': true,
            'coupons': [discount100, voucher20],
          });
        }
        if (request.url.path.endsWith('/api/coupons/validate')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          validateRequests.add(body);
          if (body['coupon_code'] == 'SECRET15') {
            return _json({
              'success': true,
              'coupon': secretPromo,
              'pricing': {
                'subtotal': body['subtotal'],
                'normal_discount_amount': 0.0,
                'remaining_eligible_amount': body['subtotal'],
                'coupon_discount_amount': 15.0,
                'deduction_mode': 'after_gst',
                'taxable_subtotal': body['subtotal'],
                'tax_percentage': 5.0,
                'tax_amount': 1.5,
                'total_including_gst': 31.5,
                'grand_total': 16.5,
              },
            });
          }
          return _json({
            'success': false,
            'error_code': 'COUPON_NOT_FOUND',
            'title': 'Invalid Coupon Code',
            'message': 'No coupon found with code "${body['coupon_code']}".',
          }, statusCode: 404);
        }
        return _json({'success': false}, statusCode: 404);
      });

      CouponModel? picked;
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // Case 1: Subtotal ₹30, Normal Discount ₹20 (Remaining Eligible ₹10) -> ₹20 Voucher blocked locally with exact popup
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  picked = await showApplyCouponDialog(
                    context,
                    subtotal: 30.0,
                    totalQuantity: 1,
                    normalDiscountType: 'fixed',
                    normalDiscountValue: 20.0,
                    normalDiscountAmount: 20.0,
                    taxPercentage: 5.0,
                  );
                },
                child: const Text('Open Coupons'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Coupons'));
      await tester.pumpAndSettle();

      expect(find.text('Apply Coupon'), findsOneWidget);
      expect(find.text('Available Coupons (2)'), findsOneWidget);
      expect(find.text('Diwali Offer'), findsOneWidget);
      expect(find.text('DIWALI100'), findsOneWidget);
      expect(find.text('Discount • Before GST'), findsOneWidget);
      expect(find.text('Cash Voucher'), findsOneWidget);
      expect(find.text('Voucher • After GST'), findsOneWidget);
      expect(find.text('Remaining Eligible: '), findsOneWidget);

      // Tap Cash Voucher card -> exceeds remaining ₹10.00
      await tester.tap(find.text('Cash Voucher'));
      await tester.pumpAndSettle();

      expect(find.text('Unable to Apply Coupon'), findsOneWidget);
      expect(find.text(OrderPricing.exceededDiscountMessage), findsOneWidget);
      expect(validateRequests, isEmpty); // Caught locally before hitting backend
      expect(picked, isNull);

      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      // Enter manual secret promo code ' secret15 ' -> calls /api/coupons/validate and returns CouponModel
      await tester.enterText(find.byType(TextField), ' secret15 ');
      await tester.tap(find.text('Apply Code'));
      await tester.pumpAndSettle();

      expect(validateRequests.length, 1);
      expect(validateRequests[0]['coupon_code'], 'SECRET15');
      expect(picked, isNotNull);
      expect(picked!.couponCode, 'SECRET15');
      expect(picked!.couponType, 'Promo Code');
    });

    testWidgets(
      'when reopening with an applied coupon under dark theme: disables re-apply on Applied card/button, guards duplicate manual code, supports Remove, and avoids overflow on compact height',
      (tester) async {
        SharedPreferences.setMockInitialValues({AppConstants.prefToken: 't'});
        final validateRequests = <Map<String, dynamic>>[];

        final discount100 = _couponJson(
          id: 1,
          name: 'Diwali Offer',
          code: 'DIWALI100',
          couponType: 'Discount',
          discountValue: 100.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );
        final promo100 = _couponJson(
          id: 2,
          name: 'Festival Promo',
          code: 'PROMO100',
          couponType: 'Promo Code',
          discountValue: 100.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );

        CouponService.instance.client = MockClient((request) async {
          if (request.url.path.endsWith('/api/coupons/available')) {
            return _json({
              'success': true,
              'coupons': [discount100, promo100],
            });
          }
          if (request.url.path.endsWith('/api/coupons/validate')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            validateRequests.add(body);
            return _json({'success': true, 'coupon': promo100});
          }
          return _json({'success': false}, statusCode: 404);
        });

        CouponModel? activeCoupon = CouponModel.fromJson(discount100);
        CouponModel? picked;

        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1024, 520);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark().copyWith(
              inputDecorationTheme: const InputDecorationTheme(
                filled: true,
                fillColor: AppConstants.inputFill,
              ),
            ),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    picked = await showApplyCouponDialog(
                      context,
                      subtotal: 1000.0,
                      totalQuantity: 1,
                      normalDiscountType: 'none',
                      normalDiscountValue: 0.0,
                      normalDiscountAmount: 0.0,
                      taxPercentage: 5.0,
                      currentlyAppliedCoupon: activeCoupon,
                      onRemoveCoupon: () => activeCoupon = null,
                    );
                  },
                  child: const Text('Change Coupon'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Change Coupon'));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byType(Dialog),
            matching: find.text('Change Coupon'),
          ),
          findsOneWidget,
        );
        expect(
          find.text('Currently Applied: Diwali Offer (DIWALI100)'),
          findsOneWidget,
        );
        expect(find.text('Applied'), findsOneWidget);

        // Tapping the already-applied card or "Applied" button must NOT re-apply or close
        await tester.ensureVisible(find.text('Applied'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Applied'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Diwali Offer'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Diwali Offer'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsOneWidget);
        expect(validateRequests, isEmpty);
        expect(picked, isNull);

        // Typing the same applied code manually informs the cashier cleanly
        await tester.ensureVisible(find.byType(TextField));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'diwali100');
        await tester.tap(find.text('Apply Code'));
        await tester.pumpAndSettle();
        expect(find.text('Coupon Already Applied'), findsOneWidget);
        expect(validateRequests, isEmpty);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();

        // Tapping Remove inside the popup clears the applied coupon and closes
        await tester.ensureVisible(find.text('Remove'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Remove'));
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
        expect(activeCoupon, isNull);
        expect(picked, isNull);
      },
    );
  });

  group('QuickSaleScreen Coupon Integration', () {
    testWidgets(
      'applies Before-GST Discount (₹945), After-GST Promo Code (₹950), removes coupon, revalidates on discount/qty edit, and submits order',
      (tester) async {
      final postedOrders = <Map<String, dynamic>>[];
      var rejectNextOrderCoupon = false;

      final diwaliDiscount = _couponJson(
        id: 1,
        name: 'Diwali Offer',
        code: 'DIWALI100',
        couponType: 'Discount',
        discountValue: 100.0,
        minPurchaseAmount: 100.0,
        minQuantity: 1,
      );
      final promo100 = _couponJson(
        id: 2,
        name: 'Festival Promo',
        code: 'PROMO100',
        couponType: 'Promo Code',
        discountValue: 100.0,
        minPurchaseAmount: 100.0,
        minQuantity: 1,
      );
      final voucher20 = _couponJson(
        id: 3,
        name: 'Save 20',
        code: 'SAVE20',
        couponType: 'Voucher',
        discountValue: 20.0,
        minPurchaseAmount: 20.0,
        minQuantity: 1,
      );
      final min150 = _couponJson(
        id: 4,
        name: 'Min 150 Deal',
        code: 'MIN150',
        couponType: 'Discount',
        discountValue: 25.0,
        minPurchaseAmount: 150.0,
        minQuantity: 1,
      );

      final allCoupons = [diwaliDiscount, promo100, voucher20, min150];

      final client = MockClient((request) async {
        final path = request.url.path;
        if (path.startsWith('/api/settings')) {
          return _json({
            'success': true,
            'settings': {
              'tax_percentage': '5.0',
              'product_grid_columns': 4,
              'show_product_images': true,
            },
          });
        }
        if (path.endsWith('/api/coupons/available')) {
          return _json({'success': true, 'coupons': allCoupons});
        }
        if (path.endsWith('/api/coupons/validate')) {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final code = (body['coupon_code'] ?? '').toString().toUpperCase();
          final found = allCoupons.firstWhere(
            (c) => c['coupon_code'] == code,
            orElse: () => <String, dynamic>{},
          );
          if (found.isEmpty) {
            return _json({'success': false, 'message': 'Not found'}, statusCode: 404);
          }
          return _json({'success': true, 'coupon': found});
        }
        if (path.endsWith('/api/orders') && request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          postedOrders.add(body);
          if (rejectNextOrderCoupon) {
            rejectNextOrderCoupon = false;
            return _json({
              'success': false,
              'error_code': 'COUPON_OUT_OF_STOCK',
              'title': 'Coupon Limit Reached',
              'message': 'This coupon was just redeemed by another cashier.',
            }, statusCode: 409);
          }
          return _json({
            'success': true,
            'order_id': 701,
            'order_number': 'ORD-701',
            'grand_total': body['grand_total'],
            'tax_amount': body['tax_amount'],
          });
        }
        if (path.startsWith('/api/payment-methods')) {
          return _json({
            'success': true,
            'payment_methods': [
              {'id': 1, 'name': 'Cash', 'code': 'cash', 'available_in': 'Both', 'is_enabled': 1},
            ],
          });
        }
        return _json({'success': true});
      });

      await _setupPosEnvironment(client: client);

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 950);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: QuickSaleScreen())));
      await _settle(tester);

      // Empty cart hides Apply Coupon button
      expect(find.text('Apply Coupon'), findsNothing);

      // Add Royal Platter (₹1,000) -> Grand Total ₹1,050.00
      await tester.tap(find.text('Royal Platter').first);
      await _settle(tester);
      expect(find.text('Apply Coupon'), findsOneWidget);
      expect(find.text('₹1050.00'), findsOneWidget);

      // 1. Apply Before-GST Discount coupon DIWALI100 (₹100) -> Taxable ₹900, Tax ₹45, Grand Total ₹945.00
      await tester.tap(find.text('Apply Coupon'));
      await _settle(tester);
      await tester.tap(find.text('Diwali Offer'));
      await _settle(tester);
      await tester.tap(find.textContaining('Done ('));
      await _settle(tester);

      expect(find.text('Change Coupon'), findsOneWidget);
      expect(find.text('Diwali Offer (DIWALI100)'), findsNothing);
      expect(find.text('Remove Coupon'), findsNothing);
      expect(find.text('Coupon (Discount · DIWALI100)'), findsNothing);
      expect(find.text('Coupon Discount'), findsOneWidget);
      expect(find.text('-₹100.00'), findsOneWidget);
      expect(find.text('Taxable Subtotal'), findsOneWidget);
      expect(find.text('₹900.00'), findsOneWidget);
      expect(find.text('₹45.00'), findsOneWidget);
      expect(find.text('₹945.00'), findsOneWidget);

      // 2. Switch to After-GST Promo Code PROMO100 (₹100) -> Tax ₹50, Total Incl GST ₹1,050, Grand Total ₹950.00
      await tester.tap(find.text('Change Coupon'));
      await _settle(tester);
      await tester.tap(
        find.descendant(of: find.byType(Dialog), matching: find.text('Clear All')),
      );
      await _settle(tester);
      await tester.tap(find.text('Festival Promo'));
      await _settle(tester);
      await tester.tap(find.textContaining('Done ('));
      await _settle(tester);

      expect(find.text('Festival Promo (PROMO100)'), findsNothing);
      expect(find.text('Coupon Promo'), findsOneWidget);
      expect(find.text('Total Including GST'), findsOneWidget);
      expect(find.text('₹1050.00'), findsOneWidget);
      expect(find.text('₹50.00'), findsOneWidget);
      expect(find.text('₹950.00'), findsOneWidget);

      // 3. Remove Coupon via Change Coupon -> Clear All -> Done restores total to ₹1,050.00
      await tester.tap(find.text('Change Coupon'));
      await _settle(tester);
      await tester.tap(
        find.descendant(of: find.byType(Dialog), matching: find.text('Clear All')),
      );
      await _settle(tester);
      await tester.tap(
        find.descendant(of: find.byType(Dialog), matching: find.text('Done')),
      );
      await _settle(tester);
      expect(find.text('Apply Coupon'), findsOneWidget);
      expect(find.text('Coupon Promo'), findsNothing);
      expect(find.text('₹1050.00'), findsOneWidget);

      // Clear cart for combined discount revalidation test: 3 x Small Bowl = ₹30.00
      while (find.byIcon(Icons.delete_outline_rounded).evaluate().isNotEmpty) {
        await tester.tap(find.byIcon(Icons.delete_outline_rounded).first);
        await _settle(tester);
      }

      for (int i = 0; i < 3; i++) {
        await tester.tap(find.text('Small Bowl').first);
        await _settle(tester);
      }

      // Apply ₹20 Voucher
      await tester.tap(find.text('Apply Coupon'));
      await _settle(tester);
      await tester.scrollUntilVisible(
        find.text('Save 20'),
        150,
        scrollable: find.descendant(
          of: find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(ListView),
          ),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.text('Save 20'));
      await _settle(tester);
      await tester.tap(find.textContaining('Done ('));
      await _settle(tester);
      expect(find.text('Save 20 (SAVE20)'), findsNothing);
      expect(find.text('Coupon Voucher'), findsOneWidget);

      // Open Add Discount -> pick ₹20 preset -> Apply -> remaining becomes ₹10 < ₹20 coupon -> auto-removes + popup!
      await tester.tap(find.text('Add Discount'));
      await _settle(tester);
      await tester.tap(find.text('₹20'));
      await _settle(tester);
      await tester.tap(find.text('Apply'));
      await _settle(tester);

      expect(find.text('Unable to Apply Coupon'), findsOneWidget);
      expect(find.text(OrderPricing.exceededDiscountMessage), findsOneWidget);
      await tester.tap(find.text('OK'));
      await _settle(tester);

      expect(find.text('Coupon Voucher'), findsNothing);
      expect(find.text('Apply Coupon'), findsOneWidget);
      // Remaining ₹10 + 5% GST ₹0.50 = ₹10.50
      expect(find.text('₹10.50'), findsOneWidget);

      // 4. Item decrement revalidation: clear -> 2 x Pasta Dish (₹200) -> apply MIN150 -> decrement to 1 (₹100) -> popup
      while (find.byIcon(Icons.delete_outline_rounded).evaluate().isNotEmpty) {
        await tester.tap(find.byIcon(Icons.delete_outline_rounded).first);
        await _settle(tester);
      }
      await tester.tap(find.text('Pasta Dish').first);
      await _settle(tester);
      await tester.tap(find.text('Pasta Dish').first);
      await _settle(tester);

      await tester.tap(find.text('Apply Coupon'));
      await _settle(tester);
      await tester.scrollUntilVisible(
        find.text('Min 150 Deal'),
        150,
        scrollable: find.descendant(
          of: find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(ListView),
          ),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.text('Min 150 Deal'));
      await _settle(tester);
      await tester.tap(find.textContaining('Done ('));
      await _settle(tester);
      expect(find.text('Min 150 Deal (MIN150)'), findsNothing);
      expect(find.text('Coupon Discount'), findsOneWidget);

      // Decrement quantity from 2 to 1 via '-' button in cart
      await tester.tap(find.byIcon(Icons.remove).first);
      await _settle(tester);
      expect(find.text('Minimum Purchase Required'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await _settle(tester);
      expect(find.text('Coupon Discount'), findsNothing);

      // 5. Re-apply MIN150 on 2 x Pasta Dish (₹200), test backend race rejection preserves cart, then place Pending Order
      await tester.tap(find.text('Pasta Dish').first);
      await _settle(tester);
      await tester.tap(find.text('Apply Coupon'));
      await _settle(tester);
      await tester.scrollUntilVisible(
        find.text('Min 150 Deal'),
        150,
        scrollable: find.descendant(
          of: find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(ListView),
          ),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.text('Min 150 Deal'));
      await _settle(tester);
      await tester.tap(find.textContaining('Done ('));
      await _settle(tester);

      rejectNextOrderCoupon = true;
      await tester.tap(find.text('Place Order'));
      await _settle(tester);
      await tester.tap(find.text('Pending Order'));
      await _settle(tester);

      // Backend returned error_code -> popup displayed, coupon cleared, cart items preserved
      expect(find.text('Coupon Limit Reached'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await _settle(tester);
      expect(find.text('Coupon Discount'), findsNothing);
      expect(find.text('Apply Coupon'), findsOneWidget);
      expect(find.text('Place Order'), findsOneWidget);

      // Re-apply MIN150 and place successfully
      await tester.tap(find.text('Apply Coupon'));
      await _settle(tester);
      await tester.scrollUntilVisible(
        find.text('Min 150 Deal'),
        150,
        scrollable: find.descendant(
          of: find.descendant(
            of: find.byType(Dialog),
            matching: find.byType(ListView),
          ),
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.text('Min 150 Deal'));
      await _settle(tester);
      await tester.tap(find.textContaining('Done ('));
      await _settle(tester);

      await tester.tap(find.text('Place Order'));
      await _settle(tester);
      await tester.tap(find.text('Pending Order'));
      await _settle(tester);

      expect(postedOrders.length, 2);
      expect(postedOrders.last['coupon_id'], 4);
      expect(postedOrders.last['coupon_code'], 'MIN150');
      expect(find.text('Order Saved as Pending'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await _settle(tester);
      expect(find.text('Your cart is empty'), findsOneWidget);
    });
  });

  group('DineInScreen Coupon Integration', () {
    testWidgets('restores staged coupon from active table order, sends remove_coupon on Complete, and applies coupon on Kitchen In',
        (tester) async {
      final postedOrders = <Map<String, dynamic>>[];
      final statusUpdates = <Map<String, dynamic>>[];

      final dinePromo = _couponJson(
        id: 21,
        name: 'Dine Promo',
        code: 'DINE100',
        couponType: 'Discount',
        discountValue: 100.0,
        minPurchaseAmount: 500.0,
        minQuantity: 1,
      );

      final client = MockClient((request) async {
        final path = request.url.path;
        final query = request.url.queryParameters;

        if (path.startsWith('/api/settings')) {
          return _json({
            'success': true,
            'settings': {
              'tax_percentage': '5.0',
              'product_grid_columns': 4,
              'show_product_images': true,
            },
          });
        }
        if (path.endsWith('/api/coupons/available')) {
          return _json({
            'success': true,
            'coupons': [dinePromo],
          });
        }
        if (path.endsWith('/api/coupons/validate')) {
          return _json({'success': true, 'coupon': dinePromo});
        }
        if (path == '/api/orders' && request.method == 'GET') {
          if (query['table_id'] == '2') {
            return _json({
              'success': true,
              'orders': [
                {
                  'id': 888,
                  'order_number': 'ORD-888',
                  'order_type': 'DineIn',
                  'order_status': 'KitchenIn',
                  'discount_type': 'none',
                  'discount_value': 0.0,
                  'applied_coupon_id': 21,
                  'applied_coupon_code': 'DINE100',
                  'coupon_deduction_mode': 'before_gst',
                  'coupon_details': {
                    'coupon_id': 21,
                    'coupon_name': 'Dine Promo',
                    'coupon_code': 'DINE100',
                    'coupon_type': 'Discount',
                    'discount_type': 'fixed',
                    'coupon_value': 100.0,
                    'deduction_mode': 'before_gst',
                    'coupon': dinePromo,
                  },
                  'items': [
                    {
                      'product_id': 1,
                      'product_name': 'Royal Platter',
                      'quantity': 1,
                      'price': 1000.0,
                    },
                  ],
                },
              ],
            });
          }
          return _json({'success': true, 'orders': []});
        }
        if (path == '/api/orders' && request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          postedOrders.add(body);
          return _json({
            'success': true,
            'order_id': 889,
            'order_number': 'ORD-889',
            'grand_total': 945.0,
            'tax_amount': 45.0,
          });
        }
        if (path.contains('/kitchen-pending')) {
          return _json({
            'success': true,
            'kitchen_sent': <String, int>{},
          });
        }
        if (path.startsWith('/api/orders/') && path.endsWith('/status') && request.method == 'PUT') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          statusUpdates.add(body);
          return _json({
            'success': true,
            'grand_total': body['remove_coupon'] == true ? 1050.0 : 945.0,
            'tax_amount': body['remove_coupon'] == true ? 50.0 : 45.0,
          });
        }
        if (path.startsWith('/api/tables/') && request.method == 'PUT') {
          return _json({'success': true});
        }
        if (path.startsWith('/api/payment-methods')) {
          return _json({
            'success': true,
            'payment_methods': [
              {'id': 1, 'name': 'Cash', 'code': 'cash', 'available_in': 'Both', 'is_enabled': 1},
            ],
          });
        }
        return _json({'success': true});
      });

      await _setupPosEnvironment(client: client);

      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1500, 950);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DineInScreen())));
      await _settle(tester);

      // 1. Open Reserved Table 2 with staged coupon -> verifies restoration & ₹945.00 breakdown
      await tester.tap(find.text('Table 2'));
      await _settle(tester);

      expect(find.text('Dine Promo (DINE100)'), findsNothing);
      expect(find.text('Change Coupon'), findsOneWidget);
      expect(find.text('Coupon Discount'), findsOneWidget);
      expect(find.text('₹945.00'), findsOneWidget);

      // Remove staged coupon via Change Coupon -> Clear All -> Done, then Complete -> sends remove_coupon: true
      await tester.tap(find.text('Change Coupon'));
      await _settle(tester);
      await tester.tap(
        find.descendant(of: find.byType(Dialog), matching: find.text('Clear All')),
      );
      await _settle(tester);
      await tester.tap(
        find.descendant(of: find.byType(Dialog), matching: find.text('Done')),
      );
      await _settle(tester);
      expect(find.text('Apply Coupon'), findsOneWidget);
      expect(find.text('₹1050.00'), findsOneWidget);

      await tester.tap(find.text('Complete'));
      await _settle(tester);
      await tester.tap(find.text('Cash'));
      await _settle(tester);
      await tester.tap(find.text('Confirm & Complete'));
      await _settle(tester);
      // Dine-In opens Receipt Preview before finalizing status + Order Completed popup
      await tester.tap(find.text('Done'));
      await _settle(tester);

      expect(statusUpdates.length, 1);
      expect(statusUpdates[0]['remove_coupon'], isTrue);
      expect(statusUpdates[0]['discount_type'], 'none');
      expect(statusUpdates[0]['discount_value'], 0.0);
      expect(statusUpdates[0].containsKey('coupon_id'), isFalse);
      expect(find.text('Order Completed!'), findsOneWidget);
      expect(find.text('Total: ₹1050.00'), findsOneWidget);

      await tester.tap(find.text('Done'));
      await _settle(tester);

      // 2. Open Available Table 1, add Royal Platter (₹1,000), apply DINE100, and send Kitchen In
      await tester.tap(find.text('Table 1'));
      await _settle(tester);
      if (find.text('Proceed').evaluate().isNotEmpty) {
        await tester.tap(find.text('Proceed'));
        await _settle(tester);
      }
      await tester.tap(find.text('Royal Platter').first);
      await _settle(tester);

      await tester.tap(find.text('Apply Coupon'));
      await _settle(tester);
      await tester.tap(find.text('Dine Promo'));
      await _settle(tester);
      await tester.tap(find.textContaining('Done ('));
      await _settle(tester);
      expect(find.text('₹945.00'), findsOneWidget);

      await tester.tap(find.text('Kitchen In'));
      await _settle(tester);

      expect(postedOrders.length, 1);
      expect(postedOrders[0]['coupon_id'], 21);
      expect(postedOrders[0]['coupon_code'], 'DINE100');
      expect(find.text('Sent to Kitchen!'), findsOneWidget);
      // Verifies savedTotal snapshot bugfix displays discounted total instead of ₹0.00
      expect(find.text('Total Amount'), findsOneWidget);
      expect(find.text('₹945.00'), findsWidgets);

      await tester.tap(find.text('Done'));
      await _settle(tester);
    });

    testWidgets(
      'keeps Normal Discount and Coupon before Kitchen In, but clears both when products are added or removed after Kitchen In',
      (tester) async {
        final postedOrders = <Map<String, dynamic>>[];
        final statusUpdates = <Map<String, dynamic>>[];
        Map<String, dynamic>? savedTable1Order;
        var table2Scenario = 1;

        final dinePromo = _couponJson(
          id: 21,
          name: 'Dine Promo',
          code: 'DINE100',
          couponType: 'Discount',
          discountValue: 100.0,
          minPurchaseAmount: 500.0,
          minQuantity: 1,
        );

        final client = MockClient((request) async {
          final path = request.url.path;
          final query = request.url.queryParameters;

          if (path.startsWith('/api/settings')) {
            return _json({
              'success': true,
              'settings': {
                'tax_percentage': '5.0',
                'product_grid_columns': 4,
                'show_product_images': true,
              },
            });
          }
          if (path.endsWith('/api/coupons/available')) {
            return _json({
              'success': true,
              'coupons': [dinePromo],
            });
          }
          if (path.endsWith('/api/coupons/validate')) {
            return _json({'success': true, 'coupon': dinePromo});
          }
          if (path == '/api/orders' && request.method == 'GET') {
            if (query['table_id'] == '1') {
              return _json({
                'success': true,
                'orders': savedTable1Order == null ? [] : [savedTable1Order],
              });
            }
            if (query['table_id'] == '2') {
              if (table2Scenario == 1) {
                // Reopened KitchenIn order with BOTH fixed discount ₹50 + DINE100
                return _json({
                  'success': true,
                  'orders': [
                    {
                      'id': 888,
                      'order_number': 'ORD-888',
                      'order_type': 'DineIn',
                      'order_status': 'KitchenIn',
                      'discount_type': 'fixed',
                      'discount_value': 50.0,
                      'discount_amount': 50.0,
                      'applied_coupon_id': 21,
                      'applied_coupon_code': 'DINE100',
                      'coupon_deduction_mode': 'before_gst',
                      'coupon_details': {
                        'coupon_id': 21,
                        'coupon_name': 'Dine Promo',
                        'coupon_code': 'DINE100',
                        'coupon_type': 'Discount',
                        'discount_type': 'fixed',
                        'coupon_value': 100.0,
                        'deduction_mode': 'before_gst',
                        'coupon': dinePromo,
                      },
                      'items': [
                        {
                          'product_id': 1,
                          'product_name': 'Royal Platter',
                          'quantity': 1,
                          'price': 1000.0,
                        },
                      ],
                    },
                  ],
                });
              } else if (table2Scenario == 2) {
                // Reopened KitchenIn order with % discount 10% + DINE100 and 2 items (remaining subtotal still satisfies coupon!)
                return _json({
                  'success': true,
                  'orders': [
                    {
                      'id': 888,
                      'order_number': 'ORD-888',
                      'order_type': 'DineIn',
                      'order_status': 'KitchenIn',
                      'discount_type': 'percentage',
                      'discount_value': 10.0,
                      'discount_amount': 210.0,
                      'applied_coupon_id': 21,
                      'applied_coupon_code': 'DINE100',
                      'coupon_deduction_mode': 'before_gst',
                      'coupon_details': {
                        'coupon_id': 21,
                        'coupon_name': 'Dine Promo',
                        'coupon_code': 'DINE100',
                        'coupon_type': 'Discount',
                        'discount_type': 'fixed',
                        'coupon_value': 100.0,
                        'deduction_mode': 'before_gst',
                        'coupon': dinePromo,
                      },
                      'items': [
                        {
                          'product_id': 1,
                          'product_name': 'Royal Platter',
                          'quantity': 2,
                          'price': 1000.0,
                        },
                        {
                          'product_id': 3,
                          'product_name': 'Pasta Dish',
                          'quantity': 1,
                          'price': 100.0,
                        },
                      ],
                    },
                  ],
                });
              } else if (table2Scenario == 3) {
                // Only Normal Discount applied
                return _json({
                  'success': true,
                  'orders': [
                    {
                      'id': 888,
                      'order_number': 'ORD-888',
                      'order_type': 'DineIn',
                      'order_status': 'KitchenIn',
                      'discount_type': 'fixed',
                      'discount_value': 50.0,
                      'discount_amount': 50.0,
                      'items': [
                        {
                          'product_id': 1,
                          'product_name': 'Royal Platter',
                          'quantity': 1,
                          'price': 1000.0,
                        },
                        {
                          'product_id': 3,
                          'product_name': 'Pasta Dish',
                          'quantity': 1,
                          'price': 100.0,
                        },
                      ],
                    },
                  ],
                });
              } else {
                // Scenario 4: Only Coupon applied (DINE100)
                return _json({
                  'success': true,
                  'orders': [
                    {
                      'id': 888,
                      'order_number': 'ORD-888',
                      'order_type': 'DineIn',
                      'order_status': 'KitchenIn',
                      'discount_type': 'none',
                      'discount_value': 0.0,
                      'applied_coupon_id': 21,
                      'applied_coupon_code': 'DINE100',
                      'coupon_deduction_mode': 'before_gst',
                      'coupon_details': {
                        'coupon_id': 21,
                        'coupon_name': 'Dine Promo',
                        'coupon_code': 'DINE100',
                        'coupon_type': 'Discount',
                        'discount_type': 'fixed',
                        'coupon_value': 100.0,
                        'deduction_mode': 'before_gst',
                        'coupon': dinePromo,
                      },
                      'items': [
                        {
                          'product_id': 1,
                          'product_name': 'Royal Platter',
                          'quantity': 1,
                          'price': 1000.0,
                        },
                      ],
                    },
                  ],
                });
              }
            }
            return _json({'success': true, 'orders': []});
          }
          if (path == '/api/orders' && request.method == 'POST') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            postedOrders.add(body);
            if (body['table_id'] == 1) {
              savedTable1Order = {
                'id': 890,
                'order_number': 'ORD-890',
                'order_type': 'DineIn',
                'order_status': 'KitchenIn',
                'discount_type': body['discount_type'],
                'discount_value': body['discount_value'],
                'discount_amount': body['discount_amount'],
                'applied_coupon_id': body['coupon_id'],
                'applied_coupon_code': body['coupon_code'],
                'coupon_deduction_mode': body['coupon_id'] != null ? 'before_gst' : null,
                if (body['coupon_id'] != null)
                  'coupon_details': {
                    'coupon_id': 21,
                    'coupon_name': 'Dine Promo',
                    'coupon_code': 'DINE100',
                    'coupon_type': 'Discount',
                    'discount_type': 'fixed',
                    'coupon_value': 100.0,
                    'deduction_mode': 'before_gst',
                    'coupon': dinePromo,
                  },
                'items': body['items'],
              };
            }
            return _json({
              'success': true,
              'order_id': body['table_id'] == 1 ? 890 : 888,
              'order_number': body['table_id'] == 1 ? 'ORD-890' : 'ORD-888',
              'grand_total': body['grand_total'] ?? 0.0,
              'tax_amount': body['tax_amount'] ?? 0.0,
            });
          }
          if (path.contains('/kitchen-pending')) {
            return _json({
              'success': true,
              'kitchen_sent': <String, int>{},
            });
          }
          if (path.startsWith('/api/orders/') && path.endsWith('/status') && request.method == 'PUT') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            statusUpdates.add(body);
            return _json({
              'success': true,
              'grand_total': 1050.0,
              'tax_amount': 50.0,
            });
          }
          if (path.startsWith('/api/tables/') && request.method == 'PUT') {
            return _json({'success': true});
          }
          if (path.startsWith('/api/payment-methods')) {
            return _json({
              'success': true,
              'payment_methods': [
                {'id': 1, 'name': 'Cash', 'code': 'cash', 'available_in': 'Both', 'is_enabled': 1},
              ],
            });
          }
          return _json({'success': true});
        });

        await _setupPosEnvironment(client: client);

        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1500, 950);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DineInScreen())));
        await _settle(tester);

        // 1. BEFORE Kitchen In on Table 1: adding/removing items keeps BOTH Normal Discount & Coupon
        await tester.tap(find.text('Table 1'));
        await _settle(tester);
        if (find.text('Proceed').evaluate().isNotEmpty) {
          await tester.tap(find.text('Proceed'));
          await _settle(tester);
        }
        await tester.tap(find.text('Royal Platter').first);
        await _settle(tester);

        await tester.tap(find.text('Add Discount'));
        await _settle(tester);
        await tester.tap(find.text('₹50'));
        await _settle(tester);
        await tester.tap(find.text('Apply'));
        await _settle(tester);
        expect(find.text('Discount: ₹50.0'), findsOneWidget);

        await tester.tap(find.text('Apply Coupon'));
        await _settle(tester);
        await tester.tap(find.text('Dine Promo'));
        await _settle(tester);
        await tester.tap(find.textContaining('Done ('));
        await _settle(tester);
        expect(find.text('Change Coupon'), findsOneWidget);
        expect(find.text('Coupon Discount'), findsOneWidget);
        expect(find.text('Dine Promo (DINE100)'), findsNothing);

        // Add Pasta Dish before Kitchen In -> discount and coupon remain
        await tester.tap(find.text('Pasta Dish').first);
        await _settle(tester);
        expect(find.text('Discount: ₹50.0'), findsOneWidget);
        expect(find.text('Coupon Discount'), findsOneWidget);

        // Remove Pasta Dish before Kitchen In -> discount and coupon remain
        await tester.tap(find.byIcon(Icons.delete_outline_rounded).last);
        await _settle(tester);
        expect(find.text('Discount: ₹50.0'), findsOneWidget);
        expect(find.text('Coupon Discount'), findsOneWidget);

        // Move Table 1 to Kitchen In with both Normal Discount & Coupon applied
        await tester.tap(find.text('Kitchen In'));
        await _settle(tester);
        expect(postedOrders.length, 1);
        expect(postedOrders[0]['discount_type'], 'fixed');
        expect(postedOrders[0]['discount_value'], 50.0);
        expect(postedOrders[0]['coupon_id'], 21);
        await tester.tap(find.text('Done'));
        await _settle(tester);

        // Reopen Table 1 (same-session flow) -> increment quantity via '+' stepper -> BOTH removed
        await tester.tap(find.text('Table 1'));
        await _settle(tester);
        expect(find.text('Discount: ₹50.0'), findsOneWidget);
        expect(find.text('Coupon Discount'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.add).first);
        await _settle(tester);
        expect(find.text('Discount: ₹50.0'), findsNothing);
        expect(find.text('Add Discount'), findsOneWidget);
        expect(find.text('Coupon Discount'), findsNothing);
        expect(find.text('Apply Coupon'), findsOneWidget);
        expect(
          find.text('Discount and coupon removed because items were modified after Kitchen In.'),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 3));
        await _settle(tester);

        await tester.tap(find.text('Kitchen In'));
        await _settle(tester);
        expect(postedOrders.length, 2);
        expect(postedOrders[1]['discount_type'], 'none');
        expect(postedOrders[1]['discount_value'], 0.0);
        expect(postedOrders[1]['discount_amount'], 0.0);
        expect(postedOrders[1].containsKey('coupon_id'), isFalse);
        await tester.tap(find.text('Done'));
        await _settle(tester);

        // 2. Reopened KitchenIn order on Table 2 -> add product card, then remove back to alreadySentToKitchen == true -> Complete sends remove_coupon + none
        table2Scenario = 1;
        await tester.tap(find.text('Table 2'));
        await _settle(tester);
        expect(find.text('Discount: ₹50.0'), findsOneWidget);
        expect(find.text('Coupon Discount'), findsOneWidget);

        // Tap Small Bowl card -> removes BOTH discount & coupon
        await tester.tap(find.text('Small Bowl').first);
        await _settle(tester);
        expect(find.text('Add Discount'), findsOneWidget);
        expect(find.text('Coupon Discount'), findsNothing);
        expect(find.text('Apply Coupon'), findsOneWidget);

        // Decrement Small Bowl back to 0 (so cart matches kitchenSent again -> alreadySentToKitchen == true)
        await tester.tap(find.byIcon(Icons.remove).last);
        await _settle(tester);
        expect(find.text('₹1050.00'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        await _settle(tester);

        await tester.tap(find.text('Complete'));
        await _settle(tester);
        await tester.tap(find.text('Cash'));
        await _settle(tester);
        await tester.tap(find.text('Confirm & Complete'));
        await _settle(tester);
        // Dine-In opens Receipt Preview before finalizing status + Order Completed popup
        await tester.tap(find.text('Done'));
        await _settle(tester);
        expect(statusUpdates.length, 1);
        expect(statusUpdates[0]['discount_type'], 'none');
        expect(statusUpdates[0]['discount_value'], 0.0);
        expect(statusUpdates[0]['remove_coupon'], isTrue);
        await tester.tap(find.text('Done'));
        await _settle(tester);

        // 3. Reopened KitchenIn order on Table 2 (Scenario 2: 10% discount + DINE100) -> '-' stepper removes BOTH even though remaining subtotal satisfies coupon!
        table2Scenario = 2;
        await tester.tap(find.text('Table 2'));
        await _settle(tester);
        if (find.text('Proceed').evaluate().isNotEmpty) {
          await tester.tap(find.text('Proceed'));
          await _settle(tester);
        }
        expect(find.text('Discount: 10.0%'), findsOneWidget);
        expect(find.text('Coupon Discount'), findsOneWidget);

        await tester.tap(find.byIcon(Icons.remove).first);
        await _settle(tester);
        expect(find.text('Discount: 10.0%'), findsNothing);
        expect(find.text('Add Discount'), findsOneWidget);
        expect(find.text('Coupon Discount'), findsNothing);
        expect(find.text('Apply Coupon'), findsOneWidget);
        await tester.tap(find.byTooltip('Back to tables'));
        await _settle(tester);

        // 4. Only Normal Discount on KitchenIn order -> delete line removes discount with specific snackbar
        table2Scenario = 3;
        await tester.tap(find.text('Table 2'));
        await _settle(tester);
        if (find.text('Proceed').evaluate().isNotEmpty) {
          await tester.tap(find.text('Proceed'));
          await _settle(tester);
        }
        expect(find.text('Discount: ₹50.0'), findsOneWidget);
        await tester.tap(find.byIcon(Icons.delete_outline_rounded).last);
        await _settle(tester);
        expect(find.text('Add Discount'), findsOneWidget);
        expect(
          find.text('Discount removed because items were modified after Kitchen In.'),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip('Back to tables'));
        await _settle(tester);

        // 5. Only Coupon on KitchenIn order -> add item removes coupon with specific snackbar
        table2Scenario = 4;
        await tester.tap(find.text('Table 2'));
        await _settle(tester);
        if (find.text('Proceed').evaluate().isNotEmpty) {
          await tester.tap(find.text('Proceed'));
          await _settle(tester);
        }
        expect(find.text('Coupon Discount'), findsOneWidget);
        await tester.tap(find.text('Small Bowl').first);
        await _settle(tester);
        expect(find.text('Coupon Discount'), findsNothing);
        expect(find.text('Apply Coupon'), findsOneWidget);
        expect(
          find.text('Coupon removed because items were modified after Kitchen In.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'reopening coupon popup after applying a coupon in QuickSale and DineIn handles Applied state and Remove cleanly',
      (tester) async {
        final dinePromo = _couponJson(
          id: 21,
          name: 'Dine Promo',
          code: 'DINE100',
          couponType: 'Discount',
          discountValue: 100.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );
        final secondPromo = _couponJson(
          id: 22,
          name: 'Festival Promo',
          code: 'PROMO50',
          couponType: 'Promo Code',
          discountValue: 50.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );
        var validateCount = 0;

        final client = MockClient((request) async {
          final path = request.url.path;
          if (path.startsWith('/api/settings')) {
            return _json({
              'success': true,
              'settings': {
                'tax_percentage': '5.0',
                'product_grid_columns': 4,
                'show_product_images': true,
              },
            });
          }
          if (path.endsWith('/api/coupons/available')) {
            return _json({
              'success': true,
              'coupons': [dinePromo, secondPromo],
            });
          }
          if (path.endsWith('/api/coupons/validate')) {
            validateCount++;
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final code = (body['coupon_code'] ?? '').toString().toUpperCase();
            return _json({
              'success': true,
              'coupon': code == 'PROMO50' ? secondPromo : dinePromo,
            });
          }
          if (path == '/api/orders' && request.method == 'GET') {
            return _json({'success': true, 'orders': []});
          }
          return _json({'success': true});
        });

        await _setupPosEnvironment(client: client);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1500, 950);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // QuickSale check
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: const Scaffold(body: QuickSaleScreen()),
          ),
        );
        await _settle(tester);

        await tester.tap(find.text('Royal Platter').first);
        await _settle(tester);
        await tester.tap(find.text('Apply Coupon'));
        await _settle(tester);
        await tester.tap(find.text('Dine Promo'));
        await _settle(tester);
        await tester.tap(find.textContaining('Done ('));
        await _settle(tester);
        expect(validateCount, 1);
        expect(find.text('Change Coupon'), findsOneWidget);

        // Click coupon button again ("Change Coupon") -> shows single summary row + View Coupons button in multi-coupon dialog
        await tester.tap(find.text('Change Coupon').first);
        await _settle(tester);
        expect(find.text('Applied Coupons (1)'), findsOneWidget);
        expect(find.text('View Coupons'), findsOneWidget);
        expect(validateCount, 1);

        // Clear all coupons and tap Done -> removes from cart cleanly
        await tester.tap(
          find.descendant(of: find.byType(Dialog), matching: find.text('Clear All')),
        );
        await _settle(tester);
        await tester.tap(
          find.descendant(of: find.byType(Dialog), matching: find.text('Done')),
        );
        await _settle(tester);
        expect(find.byType(Dialog), findsNothing);
        expect(find.text('Apply Coupon'), findsOneWidget);

        // DineIn check
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: const Scaffold(body: DineInScreen()),
          ),
        );
        await _settle(tester);

        await tester.tap(find.text('Table 1'));
        await _settle(tester);
        if (find.text('Proceed').evaluate().isNotEmpty) {
          await tester.tap(find.text('Proceed'));
          await _settle(tester);
        }
        await tester.tap(find.text('Royal Platter').first);
        await _settle(tester);
        await tester.tap(find.text('Apply Coupon'));
        await _settle(tester);
        await tester.tap(find.text('Dine Promo'));
        await _settle(tester);
        await tester.tap(find.textContaining('Done ('));
        await _settle(tester);
        expect(validateCount, 2);

        // Reopen Change Coupon in DineIn -> shows summary row; apply second coupon alongside Dine Promo
        await tester.tap(find.text('Change Coupon').first);
        await _settle(tester);
        expect(find.text('Applied Coupons (1)'), findsOneWidget);
        expect(find.text('View Coupons'), findsOneWidget);

        await tester.tap(find.text('Festival Promo'));
        await _settle(tester);
        expect(find.text('Done (2 Applied)'), findsOneWidget);
        await tester.tap(find.text('Done (2 Applied)'));
        await _settle(tester);
        expect(find.byType(Dialog), findsNothing);
        expect(validateCount, 3);
        expect(find.text('Change Coupon (2)'), findsOneWidget);
        expect(find.text('Coupon Discount'), findsOneWidget);
        expect(find.text('Coupon Promo'), findsOneWidget);
        expect(find.text('Dine Promo (DINE100)'), findsNothing);
        expect(find.text('Festival Promo (PROMO50)'), findsNothing);
      },
    );

    testWidgets(
      'QuickSaleScreen Multi-Coupon: applies multiple coupons + stacks same-coupon quantity + submits coupons array',
      (tester) async {
        final postedOrders = <Map<String, dynamic>>[];

        final diwali100 = _couponJson(
          id: 31,
          name: 'Diwali Offer',
          code: 'DIWALI100',
          couponType: 'Discount',
          discountValue: 100.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );
        final promo100 = _couponJson(
          id: 32,
          name: 'Festival Promo',
          code: 'PROMO100',
          couponType: 'Promo Code',
          discountValue: 100.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );

        final client = MockClient((request) async {
          final path = request.url.path;
          if (path.startsWith('/api/settings')) {
            return _json({
              'success': true,
              'settings': {
                'tax_percentage': '5.0',
                'product_grid_columns': 4,
              },
            });
          }
          if (path.startsWith('/api/taxes')) {
            return _json({'success': true, 'taxes': [], 'tax_groups': []});
          }
          if (path.endsWith('/api/coupons/available') && request.method == 'GET') {
            return _json({'success': true, 'coupons': [diwali100, promo100]});
          }
          if (path.endsWith('/api/coupons/validate')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final code = (body['coupon_code'] ?? '').toString().toUpperCase();
            return _json({
              'success': true,
              'coupon': code == 'PROMO100' ? promo100 : diwali100,
            });
          }
          if (path == '/api/orders' && request.method == 'POST') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            postedOrders.add(body);
            return _json({
              'success': true,
              'order_id': 9101,
              'order_number': 'ORD-9101',
              'order': {
                'id': 9101,
                'order_number': 'ORD-9101',
                ...body,
              },
            }, statusCode: 201);
          }
          return _json({'success': true});
        });

        await _setupPosEnvironment(client: client);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1500, 950);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: const Scaffold(body: QuickSaleScreen()),
          ),
        );
        await _settle(tester);

        await tester.tap(find.text('Royal Platter').first);
        await _settle(tester);

        // Apply Diwali Offer (qty=1 -> increment via + in dialog to qty=2) + Festival Promo (qty=1)
        await tester.tap(find.text('Apply Coupon'));
        await _settle(tester);
        await tester.tap(find.text('Diwali Offer'));
        await _settle(tester);
        await tester.tap(
          find.descendant(of: find.byType(Dialog), matching: find.byIcon(Icons.add)).first,
        );
        await _settle(tester);
        await tester.tap(find.text('Festival Promo'));
        await _settle(tester);

        expect(find.text('Done (3 Applied)'), findsOneWidget);
        await tester.tap(find.text('Done (3 Applied)'));
        await _settle(tester);

        // Cart shows only category totals (Coupon Discount -₹200.00 + Coupon Promo -₹100.00), no individual coupon entries
        // Subtotal ₹1,000 -> Taxable ₹800 -> GST ₹40 -> Total Incl GST ₹840 -> Grand Total ₹740.00
        expect(find.text('Change Coupon (3)'), findsOneWidget);
        expect(find.text('Diwali Offer (DIWALI100)'), findsNothing);
        expect(find.text('Festival Promo (PROMO100)'), findsNothing);
        expect(find.text('Coupon Discount'), findsOneWidget);
        expect(find.text('-₹200.00'), findsOneWidget);
        expect(find.text('₹800.00'), findsOneWidget);
        expect(find.text('₹40.00'), findsOneWidget);
        expect(find.text('₹840.00'), findsOneWidget);
        expect(find.text('Coupon Promo'), findsOneWidget);
        expect(find.text('-₹100.00'), findsOneWidget);
        expect(find.text('₹740.00'), findsOneWidget);

        // Decrement Diwali qty inside Change Coupon -> View Coupons popup (from 2 to 1) -> Total ₹845.00
        await tester.tap(find.text('Change Coupon (3)'));
        await _settle(tester);
        await tester.tap(find.text('View Coupons'));
        await _settle(tester);
        await tester.tap(
          find.descendant(
            of: find.byType(Dialog).last,
            matching: find.byTooltip('Decrease quantity'),
          ).first,
        );
        await _settle(tester);
        await tester.tap(find.text('Close'));
        await _settle(tester);
        await tester.tap(find.text('Done (2 Applied)'));
        await _settle(tester);
        expect(find.text('Change Coupon (2)'), findsOneWidget);
        expect(find.text('₹845.00'), findsOneWidget);

        // Place Pending Order -> sends coupons array
        await tester.tap(find.text('Place Order'));
        await _settle(tester);
        await tester.tap(find.text('Pending Order'));
        await _settle(tester);

        expect(postedOrders.length, 1);
        final sentCoupons = postedOrders.first['coupons'] as List<dynamic>;
        expect(sentCoupons.length, 2);
        expect(sentCoupons[0]['coupon_code'], 'DIWALI100');
        expect(sentCoupons[0]['quantity'], 1);
        expect(sentCoupons[1]['coupon_code'], 'PROMO100');
        expect(sentCoupons[1]['quantity'], 1);
      },
    );

    testWidgets(
      'DineInScreen Multi-Coupon: applies multiple coupons + qty stacking on KitchenIn and restores on reopen',
      (tester) async {
        final postedOrders = <Map<String, dynamic>>[];
        Map<String, dynamic>? savedTable1Order;

        final dinePromo = _couponJson(
          id: 41,
          name: 'Dine Promo',
          code: 'DINE100',
          couponType: 'Discount',
          discountValue: 100.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );
        final festivalPromo = _couponJson(
          id: 42,
          name: 'Festival Promo',
          code: 'PROMO50',
          couponType: 'Promo Code',
          discountValue: 50.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );

        final client = MockClient((request) async {
          final path = request.url.path;
          final query = request.url.queryParameters;
          if (path.startsWith('/api/settings')) {
            return _json({
              'success': true,
              'settings': {
                'tax_percentage': '5.0',
                'product_grid_columns': 4,
              },
            });
          }
          if (path.startsWith('/api/taxes')) {
            return _json({'success': true, 'taxes': [], 'tax_groups': []});
          }
          if (path.endsWith('/api/coupons/available') && request.method == 'GET') {
            return _json({'success': true, 'coupons': [dinePromo, festivalPromo]});
          }
          if (path.endsWith('/api/coupons/validate')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final code = (body['coupon_code'] ?? '').toString().toUpperCase();
            return _json({
              'success': true,
              'coupon': code == 'PROMO50' ? festivalPromo : dinePromo,
            });
          }
          if (path == '/api/orders' && request.method == 'GET') {
            if (query['table_id'] == '1' && savedTable1Order != null) {
              return _json({'success': true, 'orders': [savedTable1Order]});
            }
            return _json({'success': true, 'orders': []});
          }
          if (path == '/api/orders' && request.method == 'POST') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            postedOrders.add(body);
            savedTable1Order = {
              'id': 9201,
              'order_number': 'ORD-9201',
              'table_id': 1,
              'table_name': 'Table 1',
              'order_status': 'KitchenIn',
              'discount_type': 'none',
              'discount_value': 0.0,
              'coupon_deduction_mode': 'mixed',
              'applied_coupons': [
                {
                  'coupon_id': 41,
                  'coupon_name': 'Dine Promo',
                  'coupon_code': 'DINE100',
                  'coupon_type': 'Discount',
                  'discount_type': 'fixed',
                  'coupon_value': 100.0,
                  'quantity': 2,
                  'deduction_mode': 'before_gst',
                  'coupon': dinePromo,
                },
                {
                  'coupon_id': 42,
                  'coupon_name': 'Festival Promo',
                  'coupon_code': 'PROMO50',
                  'coupon_type': 'Promo Code',
                  'discount_type': 'fixed',
                  'coupon_value': 50.0,
                  'quantity': 1,
                  'deduction_mode': 'after_gst',
                  'coupon': festivalPromo,
                },
              ],
              'items': body['items'],
            };
            return _json({
              'success': true,
              'order_id': 9201,
              'order_number': 'ORD-9201',
              'order': savedTable1Order,
            }, statusCode: 201);
          }
          if (path.startsWith('/api/tables/') && request.method == 'PUT') {
            return _json({'success': true});
          }
          return _json({'success': true});
        });

        await _setupPosEnvironment(client: client);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1500, 950);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: const Scaffold(body: DineInScreen()),
          ),
        );
        await _settle(tester);

        await tester.tap(find.text('Table 1'));
        await _settle(tester);
        if (find.text('Proceed').evaluate().isNotEmpty) {
          await tester.tap(find.text('Proceed'));
          await _settle(tester);
        }
        await tester.tap(find.text('Royal Platter').first);
        await _settle(tester);

        await tester.tap(find.text('Apply Coupon'));
        await _settle(tester);
        await tester.tap(find.text('Dine Promo'));
        await _settle(tester);
        await tester.tap(
          find.descendant(of: find.byType(Dialog), matching: find.byIcon(Icons.add)).first,
        );
        await _settle(tester);
        await tester.tap(find.text('Festival Promo'));
        await _settle(tester);
        expect(find.text('Done (3 Applied)'), findsOneWidget);
        await tester.tap(find.text('Done (3 Applied)'));
        await _settle(tester);

        // 1000 - 200 (DINE100 x2) = 800 -> +5% 40 = 840 - 50 (PROMO50) = ₹790.00
        expect(find.text('₹790.00'), findsOneWidget);

        await tester.tap(find.text('Kitchen In'));
        await _settle(tester);
        expect(postedOrders.length, 1);
        final sentCoupons = postedOrders.first['coupons'] as List<dynamic>;
        expect(sentCoupons.length, 2);
        expect(sentCoupons[0]['quantity'], 2);
        expect(sentCoupons[1]['quantity'], 1);
        expect(find.text('Total Amount'), findsOneWidget);
        expect(find.text('₹790.00'), findsWidgets);
        await tester.tap(find.text('Done'));
        await _settle(tester);

        // Reopen Table 1 -> restores both coupons and qty=2 cleanly
        await tester.tap(find.text('Table 1'));
        await _settle(tester);
        if (find.text('Proceed').evaluate().isNotEmpty) {
          await tester.tap(find.text('Proceed'));
          await _settle(tester);
        }
        expect(find.text('Change Coupon (3)'), findsOneWidget);
        expect(find.text('Coupon Discount'), findsOneWidget);
        expect(find.text('Coupon Promo'), findsOneWidget);
        expect(find.text('Dine Promo (DINE100)'), findsNothing);
        expect(find.text('Festival Promo (PROMO50)'), findsNothing);
        expect(find.text('₹790.00'), findsOneWidget);
      },
    );

    testWidgets(
      'Coupon Management Popup shows single summary row and opens View Coupons expandable popup with vertical scroll beyond 6 items',
      (tester) async {
        final coupons = <Map<String, dynamic>>[
          _couponJson(
            id: 101,
            name: 'Disc One',
            code: 'DISC1',
            couponType: 'Discount',
            discountValue: 20.0,
            minPurchaseAmount: 10.0,
            minQuantity: 1,
          ),
          _couponJson(
            id: 102,
            name: 'Vouch Two',
            code: 'VOUCH2',
            couponType: 'Voucher',
            discountValue: 30.0,
            minPurchaseAmount: 10.0,
            minQuantity: 1,
          ),
          _couponJson(
            id: 103,
            name: 'Promo Three',
            code: 'PROMO3',
            couponType: 'Promo Code',
            discountValue: 40.0,
            minPurchaseAmount: 10.0,
            minQuantity: 1,
          ),
          _couponJson(
            id: 104,
            name: 'Promo Four',
            code: 'PROMO4',
            couponType: 'Promo Code',
            discountValue: 15.0,
            minPurchaseAmount: 10.0,
            minQuantity: 1,
          ),
          _couponJson(
            id: 105,
            name: 'Disc Five',
            code: 'DISC5',
            couponType: 'Discount',
            discountValue: 10.0,
            minPurchaseAmount: 10.0,
            minQuantity: 1,
          ),
          _couponJson(
            id: 106,
            name: 'Vouch Six',
            code: 'VOUCH6',
            couponType: 'Voucher',
            discountValue: 25.0,
            minPurchaseAmount: 10.0,
            minQuantity: 1,
          ),
          _couponJson(
            id: 107,
            name: 'Promo Seven',
            code: 'PROMO7',
            couponType: 'Promo Code',
            discountValue: 5.0,
            minPurchaseAmount: 10.0,
            minQuantity: 1,
          ),
        ];

        CouponService.instance.client = MockClient((request) async {
          if (request.url.path.endsWith('/api/coupons/available')) {
            return _json({'success': true, 'coupons': coupons});
          }
          if (request.url.path.endsWith('/api/coupons/validate')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final cid = AppConstants.parseInt(body['coupon_id'], 0);
            final matched = coupons.firstWhere(
              (c) => c['id'] == cid,
              orElse: () => coupons.first,
            );
            return _json({'success': true, 'coupon': matched});
          }
          return _json({'success': true});
        });

        final initialEntries = coupons
            .map((c) => AppliedCouponEntry(coupon: CouponModel.fromJson(c), quantity: 1))
            .toList();

        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1280, 900);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showApplyMultiCouponDialog(
                    ctx,
                    subtotal: 1000.0,
                    totalQuantity: 5,
                    normalDiscountType: 'none',
                    normalDiscountValue: 0.0,
                    normalDiscountAmount: 0.0,
                    taxPercentage: 5.0,
                    initialCoupons: initialEntries,
                  ),
                  child: const Text('Open Coupons'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Coupons'));
        await _settle(tester);

        // Single summary row at top: title + combined ₹145.00 + View Coupons button
        expect(find.text('Applied Coupons (7)'), findsOneWidget);
        expect(find.text('-₹145.00'), findsOneWidget);
        expect(find.text('View Coupons'), findsOneWidget);

        // Open View Coupons popup -> distinct GST timing badges, expandable details, and scrollbar for >6 items
        await tester.tap(find.text('View Coupons'));
        await _settle(tester);

        expect(find.text('Applied Coupons (7)'), findsWidgets);
        expect(find.text('Discount · Applied Before GST'), findsWidgets);
        expect(find.text('Voucher · Applied After GST'), findsWidgets);
        expect(find.text('Promo Code · Applied After GST'), findsWidgets);
        expect(find.byType(Scrollbar), findsOneWidget);

        // First 6 coupons are visible; 7th coupon is reachable via scroll
        for (final name in ['Disc One', 'Vouch Two', 'Promo Three', 'Promo Four', 'Disc Five', 'Vouch Six']) {
          expect(
            find.descendant(of: find.byType(Dialog).last, matching: find.text(name)),
            findsOneWidget,
          );
        }

        // Expand first coupon to inspect Before GST detail row, then collapse
        await tester.tap(
          find.descendant(of: find.byType(Dialog).last, matching: find.text('Disc One')).first,
        );
        await _settle(tester);
        expect(find.text('Discount applied before GST'), findsOneWidget);
        await tester.tap(
          find.descendant(of: find.byType(Dialog).last, matching: find.text('Disc One')).first,
        );
        await _settle(tester);

        // Scroll to inspect Promo Seven (7th item beyond 6-item viewport), then expand Promo Three
        await tester.scrollUntilVisible(
          find.descendant(of: find.byType(Dialog).last, matching: find.text('Promo Seven')),
          80,
          scrollable: find.descendant(
            of: find.byType(Dialog).last,
            matching: find.byType(Scrollable),
          ),
        );
        expect(
          find.descendant(of: find.byType(Dialog).last, matching: find.text('Promo Seven')),
          findsOneWidget,
        );

        await tester.scrollUntilVisible(
          find.descendant(of: find.byType(Dialog).last, matching: find.text('Promo Three')),
          -80,
          scrollable: find.descendant(
            of: find.byType(Dialog).last,
            matching: find.byType(Scrollable),
          ),
        );
        await tester.tap(
          find.descendant(of: find.byType(Dialog).last, matching: find.text('Promo Three')),
        );
        await _settle(tester);
        expect(find.text('Discount applied after GST'), findsOneWidget);

        // Increment Promo Three via '+' inside its View Coupons row -> updates count from 7 to 8 and total to ₹185.00
        await tester.tap(
          find.descendant(
            of: find.ancestor(
              of: find.descendant(
                of: find.byType(Dialog).last,
                matching: find.text('Promo Three'),
              ).first,
              matching: find.byType(InkWell),
            ).first,
            matching: find.byTooltip('Increase quantity'),
          ),
        );
        await _settle(tester);
        expect(find.text('Applied Coupons (8)'), findsWidgets);
        expect(find.text('-₹185.00'), findsWidgets);

        await tester.tap(find.text('Close'));
        await _settle(tester);
        expect(find.text('Done (8 Applied)'), findsOneWidget);
      },
    );

    testWidgets(
      'Cart displays combined category totals (4 promo codes ₹40+₹100+₹15+₹0 = ₹155 under Coupon Promo, plus separate Coupon Discount and Coupon Voucher)',
      (tester) async {
        final discCoupon = _couponJson(
          id: 201,
          name: 'Cart Disc',
          code: 'DISC50',
          couponType: 'Discount',
          discountValue: 50.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );
        final voucherCoupon = _couponJson(
          id: 202,
          name: 'Cart Vouch',
          code: 'VOUCH30',
          couponType: 'Voucher',
          discountValue: 30.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );
        final promo40 = _couponJson(
          id: 203,
          name: 'Promo Forty',
          code: 'P40',
          couponType: 'Promo Code',
          discountValue: 40.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );
        final promo100 = _couponJson(
          id: 204,
          name: 'Promo Hundred',
          code: 'P100',
          couponType: 'Promo Code',
          discountValue: 100.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );
        final promo15 = _couponJson(
          id: 205,
          name: 'Promo Fifteen',
          code: 'P15',
          couponType: 'Promo Code',
          discountValue: 15.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );
        final promo0 = _couponJson(
          id: 206,
          name: 'Promo Zero',
          code: 'P0',
          couponType: 'Promo Code',
          discountValue: 0.0,
          minPurchaseAmount: 100.0,
          minQuantity: 1,
        );
        final selectableCoupons = [discCoupon, voucherCoupon, promo40, promo100, promo15];
        final restoredTableCoupons = [
          discCoupon,
          voucherCoupon,
          promo40,
          promo100,
          promo15,
          promo0,
        ]
            .map(
              (c) => {
                'coupon_id': c['id'],
                'coupon_name': c['coupon_name'],
                'coupon_code': c['coupon_code'],
                'coupon_type': c['coupon_type'],
                'discount_type': c['discount_type'],
                'coupon_value': c['discount_value'],
                'deduction_mode': c['deduction_mode'],
                'quantity': 1,
                'coupon': c,
              },
            )
            .toList();

        final client = MockClient((request) async {
          final path = request.url.path;
          final query = request.url.queryParameters;
          if (path.startsWith('/api/settings')) {
            return _json({
              'success': true,
              'settings': {'tax_percentage': '5.0', 'product_grid_columns': 4},
            });
          }
          if (path.startsWith('/api/taxes')) {
            return _json({'success': true, 'taxes': [], 'tax_groups': []});
          }
          if (path.endsWith('/api/coupons/available')) {
            return _json({'success': true, 'coupons': selectableCoupons});
          }
          if (path.endsWith('/api/coupons/validate')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final code = (body['coupon_code'] ?? '').toString().toUpperCase();
            final matched = selectableCoupons.firstWhere(
              (c) => c['coupon_code'] == code,
              orElse: () => discCoupon,
            );
            return _json({'success': true, 'coupon': matched});
          }
          if (path == '/api/orders' && request.method == 'GET' && query['table_id'] == '2') {
            return _json({
              'success': true,
              'orders': [
                {
                  'id': 888,
                  'order_number': 'ORD-888',
                  'order_type': 'DineIn',
                  'order_status': 'KitchenIn',
                  'discount_type': 'none',
                  'discount_value': 0.0,
                  'coupon_deduction_mode': 'mixed',
                  'applied_coupons': restoredTableCoupons,
                  'items': [
                    {
                      'product_id': 1,
                      'product_name': 'Royal Platter',
                      'quantity': 1,
                      'price': 1000.0,
                    },
                  ],
                },
              ],
            });
          }
          return _json({'success': true});
        });

        await _setupPosEnvironment(client: client);
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1500, 950);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // 1. QuickSaleScreen: apply Discount + Voucher + 3 Promo Codes -> separate combined category rows
        await tester.pumpWidget(const MaterialApp(home: Scaffold(body: QuickSaleScreen())));
        await _settle(tester);

        await tester.tap(find.text('Royal Platter').first);
        await _settle(tester);

        await tester.tap(find.text('Apply Coupon'));
        await _settle(tester);
        for (final label in ['Cart Disc', 'Cart Vouch', 'Promo Forty', 'Promo Hundred', 'Promo Fifteen']) {
          await tester.scrollUntilVisible(
            find.text(label),
            120,
            scrollable: find.descendant(
              of: find.descendant(of: find.byType(Dialog), matching: find.byType(ListView)),
              matching: find.byType(Scrollable),
            ),
          );
          await tester.tap(find.text(label));
          await _settle(tester);
        }
        expect(find.text('Done (5 Applied)'), findsOneWidget);
        await tester.tap(find.text('Done (5 Applied)'));
        await _settle(tester);

        expect(find.text('Change Coupon (5)'), findsOneWidget);
        expect(find.text('Coupon Discount'), findsOneWidget);
        expect(find.text('-₹50.00'), findsOneWidget);
        expect(find.text('Coupon Voucher'), findsOneWidget);
        expect(find.text('-₹30.00'), findsOneWidget);
        expect(find.text('Coupon Promo'), findsOneWidget);
        expect(find.text('-₹155.00'), findsOneWidget);
        expect(find.text('₹812.50'), findsOneWidget);
        expect(find.textContaining('Promo Forty'), findsNothing);
        expect(find.textContaining('Promo Hundred'), findsNothing);

        // 2. DineInScreen: restore 4 promo codes (₹40+₹100+₹15+₹0 = ₹155) + Discount (₹50) + Voucher (₹30)
        await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DineInScreen())));
        await _settle(tester);
        await tester.tap(find.text('Table 2'));
        await _settle(tester);

        expect(find.text('Change Coupon (6)'), findsOneWidget);
        expect(find.text('Coupon Discount'), findsOneWidget);
        expect(find.text('-₹50.00'), findsOneWidget);
        expect(find.text('Coupon Voucher'), findsOneWidget);
        expect(find.text('-₹30.00'), findsOneWidget);
        expect(find.text('Coupon Promo'), findsOneWidget);
        expect(find.text('-₹155.00'), findsOneWidget);
        expect(find.text('₹812.50'), findsOneWidget);
        expect(find.textContaining('Promo Zero'), findsNothing);
        expect(find.textContaining('P40'), findsNothing);
      },
    );

    testWidgets(
      'Manage Coupons popup keeps manual code field, coupon list, and bottom action buttons visible within dialog bounds on 1280x720, 1024x600, and 390x480 viewports',
      (tester) async {
        final coupons = [
          _couponJson(
            id: 201,
            name: 'Festival Ten',
            code: 'FEST10',
            couponType: 'Discount',
            discountValue: 10.0,
            minPurchaseAmount: 10.0,
            minQuantity: 1,
          ),
          _couponJson(
            id: 202,
            name: 'Voucher Twenty',
            code: 'VOUCH20',
            couponType: 'Voucher',
            discountValue: 20.0,
            minPurchaseAmount: 10.0,
            minQuantity: 1,
          ),
        ];

        CouponService.instance.client = MockClient((request) async {
          if (request.url.path.endsWith('/api/coupons/available')) {
            return _json({'success': true, 'coupons': coupons});
          }
          return _json({'success': true});
        });

        final initial = [
          AppliedCouponEntry(coupon: CouponModel.fromJson(coupons.first), quantity: 1),
        ];

        for (final size in const [
          Size(1280, 720),
          Size(1024, 600),
          Size(390, 480),
        ]) {
          tester.view.devicePixelRatio = 1.0;
          tester.view.physicalSize = size;

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () => showApplyMultiCouponDialog(
                      ctx,
                      subtotal: 500.0,
                      totalQuantity: 3,
                      normalDiscountType: 'none',
                      normalDiscountValue: 0.0,
                      normalDiscountAmount: 0.0,
                      taxPercentage: 5.0,
                      initialCoupons: initial,
                    ),
                    child: const Text('Open Manage'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Open Manage'));
          await _settle(tester);

          expect(tester.takeException(), isNull);
          expect(find.text('Manage Coupons (1)'), findsOneWidget);

          final dialogRect = tester.getRect(find.byType(Dialog));
          expect(dialogRect.bottom, lessThanOrEqualTo(size.height + 0.1));

          for (final label in ['Clear All', 'Cancel', 'Done (1 Applied)']) {
            final rect = tester.getRect(find.text(label));
            expect(rect.top, greaterThanOrEqualTo(dialogRect.top - 0.1));
            expect(rect.bottom, lessThanOrEqualTo(dialogRect.bottom + 0.1));
            expect(rect.right, lessThanOrEqualTo(dialogRect.right + 0.1));
          }

          if (size.height >= 600) {
            final codeRect = tester.getRect(find.byType(TextField));
            expect(codeRect.bottom, lessThanOrEqualTo(dialogRect.bottom + 0.1));
            final listRect = tester.getRect(find.byType(ListView));
            expect(listRect.height, greaterThanOrEqualTo(150.0));
            expect(listRect.bottom, lessThanOrEqualTo(dialogRect.bottom + 0.1));
          }

          await tester.tap(find.text('Cancel'));
          await _settle(tester);
        }

        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );
  });
}

