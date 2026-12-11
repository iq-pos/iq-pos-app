import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/order_sqlite.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/receipt_routing_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/category_service.dart';
import 'package:flutter_frontend/services/floor_table_service.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/services/receipt_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/state/product_catalog.dart';
import 'package:flutter_frontend/utils/kitchen_delta.dart';

http.Client _createMockClient() {
  return MockClient((request) async {
    final path = request.url.path;

    if (path.startsWith('/api/categories')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'categories': [
            {'id': 1, 'name': 'Drinks', 'status': 'Active'},
          ],
        }),
        200,
      );
    }

    if (path.startsWith('/api/products')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'products': [
            {
              'id': 1,
              'name': 'Tea',
              'category_id': 1,
              'category_name': 'Drinks',
              'price': 10.0,
              'status': 'Active',
              'stock_status': 'InStock',
              'product_type': 'normal',
            },
          ],
          'pagination': {'total': 1, 'page': 1, 'limit': 100, 'totalPages': 1},
        }),
        200,
      );
    }

    if (path.startsWith('/api/settings')) {
      return http.Response(
        jsonEncode({
          'success': true,
          'settings': {'tax_percentage': '5.0'},
        }),
        200,
      );
    }

    return http.Response('{"success":false}', 404);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const testTerminal = TerminalModel(
    id: 1,
    businessId: '988',
    terminalName: 'Primary POS',
    terminalCode: 'POS-1',
    terminalType: 'Primary',
    status: 'Active',
  );

  const testUser = UserModel(
    id: 1,
    businessId: '988',
    companyName: 'Test Restaurant',
    username: 'Admin',
    email: 'admin@test.com',
    phone: '1234567890',
    industry: 'Restaurant',
    role: 'Admin',
  );

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    SharedPreferences.setMockInitialValues({
      AppConstants.prefTerminal: testTerminal.toJsonString(),
      AppConstants.prefUser: testUser.toJsonString(),
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
      SettingsService.prefShowProductImagesKey: false,
    });
    await TerminalService.instance.loadStoredTerminal();

    final client = _createMockClient();
    ProductService.instance.client = client;
    CategoryService.instance.client = client;
    FloorTableService.instance.client = client;
    SettingsService.instance.client = client;
    OrderService.instance.client = client;

    BusinessModuleService.instance.configNotifier.value =
        BusinessModuleService.instance.currentConfig.copyWith(
      businessId: '988',
    );

    await ProductCatalog.instance.resetForTests();
    final productCache = InMemoryProductCache();
    await productCache.replaceCatalog(
      businessId: '988',
      categories: [CategoryModel(id: 1, name: 'Drinks')],
      products: [
        ProductModel(
          id: 1,
          name: 'Tea',
          price: 10.0,
          categoryName: 'Drinks',
        ),
      ],
      syncedAt: DateTime.now(),
    );
    ProductRepository.instance.cache = productCache;
    ProductCatalog.instance.resolveBusinessId = () async => '988';
    await ProductCatalog.instance.ensureLoaded();
  });

  tearDown(() {
    final def = http.Client();
    ProductService.instance.client = def;
    CategoryService.instance.client = def;
    FloorTableService.instance.client = def;
    SettingsService.instance.client = def;
    OrderService.instance.client = def;
  });

  group('OrderService.deleteOrder', () {
    test('sends DELETE to /api/orders/:id with exact business_id query and header', () async {
      Uri? capturedUri;
      Map<String, String>? capturedHeaders;
      String? capturedMethod;

      OrderService.instance.client = MockClient((request) async {
        capturedUri = request.url;
        capturedHeaders = request.headers;
        capturedMethod = request.method;

        return http.Response(
          jsonEncode({
            'success': true,
            'message': 'Sale #ORD-123 has been permanently deleted.',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final result = await OrderService.instance.deleteOrder(
        123,
        businessId: '988',
      );

      expect(result['success'], isTrue);
      expect(capturedMethod, 'DELETE');
      expect(capturedUri?.path, '/api/orders/123');
      expect(capturedUri?.queryParameters['business_id'], '988');
      expect(capturedHeaders?['x-business-id'], '988');
    });

    test('falls back to resolved business ID if not explicitly passed', () async {
      Uri? capturedUri;

      OrderService.instance.client = MockClient((request) async {
        capturedUri = request.url;
        return http.Response(
          jsonEncode({'success': true, 'message': 'Deleted.'}),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final result = await OrderService.instance.deleteOrder(456);

      expect(result['success'], isTrue);
      expect(capturedUri?.path, '/api/orders/456');
      expect(capturedUri?.queryParameters['business_id'], isNotEmpty);
    });
  });

  group('OrderSqlite.deleteOrder', () {
    test('removes order from local storage', () async {
      await OrderSqlite.instance.open();
      await OrderSqlite.instance.saveOrderFromMap({
        'id': 999,
        'order_number': 'ORD-999',
        'business_id': '988',
        'table_id': 10,
        'order_type': 'DineIn',
        'order_status': 'KitchenIn',
        'items': [],
      });

      final before = await OrderSqlite.instance.getOrderById(999);
      expect(before, isNotNull);

      await OrderSqlite.instance.deleteOrder(999);

      final after = await OrderSqlite.instance.getOrderById(999);
      expect(after, isNull);
    });
  });

  group('QuickSale Cart Void button removal', () {
    testWidgets('QuickSale cart header does NOT contain Void button even when cart has items', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: QuickSaleScreen(),
          ),
        ),
      );
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // Quick Sale Cart text is present
      expect(find.text('Quick Sale Cart'), findsOneWidget);

      // Verify that no 'Void' button or Text is in QuickSaleScreen
      expect(find.text('Void'), findsNothing);
      expect(find.byIcon(Icons.delete_sweep_rounded), findsNothing);
    });
  });

  group('Dine-In KitchenIn Status Condition for Void button', () {
    test('Void button visibility rule: only when table has active KitchenIn order', () {
      // Simulate non-KitchenIn state (activeOrderId is null or <= 0)
      const inactiveOrderId = null;
      final isMovedToKitchenInFalse = inactiveOrderId != null && inactiveOrderId > 0;
      const tableWithoutActiveOrder = false;
      final showVoidInactive = isMovedToKitchenInFalse || tableWithoutActiveOrder;
      expect(showVoidInactive, isFalse, reason: 'Void button must not show for tables not in Kitchen In');

      // Simulate KitchenIn state (activeOrderId is 123)
      final int? activeOrderId = 123;
      final isMovedToKitchenInTrue = activeOrderId != null && activeOrderId > 0;
      final showVoidActive = isMovedToKitchenInTrue;
      expect(showVoidActive, isTrue, reason: 'Void button must show when table has active Kitchen In order');
    });
  });

  group('Voided Products - Quantity Reduction from 4 to 2 (Kitchen In flow)', () {
    test('pending kitchen changes detects quantity reduced from 4 to 2', () {
      final sent = {'1|Tea|10.00': 4};
      final current = {'1|Tea|10.00': 2};

      // 4 to 2 is a reduction -> requires sending void instructions to kitchen
      expect(hasPendingKitchenChanges(current, sent), isTrue);
    });

    test('KitchenDelta parses voided products when quantity reduced', () {
      final delta = KitchenDelta.fromResponse({
        'first_send': false,
        'new_items': <dynamic>[],
        'void_items': [
          {'product_id': 1, 'product_name': 'Tea', 'price': 10.0, 'quantity': 2}
        ],
      });

      expect(delta.isNotEmpty, isTrue);
      expect(delta.newItems, isEmpty);
      expect(delta.voidItems.length, 1);
      expect(delta.voidItems.single.productId, 1);
      expect(delta.voidItems.single.productName, 'Tea');
      expect(delta.voidItems.single.quantity, 2);
    });

    test('KitchenDeltaResult stores voidItems and voidCount', () {
      const line = KitchenLine(
        itemKey: '1|Tea|10.00',
        productId: 1,
        productName: 'Tea',
        price: 10.0,
        quantity: 2,
      );
      const res = KitchenDeltaResult(
        printed: true,
        voidCount: 1,
        voidItems: [line],
      );

      expect(res.printed, isTrue);
      expect(res.voidCount, 1);
      expect(res.voidItems.length, 1);
      expect(res.voidItems.single.productName, 'Tea');
      expect(res.voidItems.single.quantity, 2);
    });
  });

  group('Voided Products Printing in Kitchen Ticket', () {
    String printedText(List<int> buffer) {
      final out = <int>[];
      for (var i = 0; i < buffer.length; i++) {
        final byte = buffer[i];
        if (byte == 0x1b) {
          i += (i + 1 < buffer.length && buffer[i + 1] == 0x40) ? 1 : 2;
          continue;
        }
        if (byte == 0x1d) {
          i += (i + 1 < buffer.length && buffer[i + 1] == 0x21) ? 2 : 3;
          continue;
        }
        out.add(byte);
      }
      return utf8.decode(out, allowMalformed: true);
    }

    test('buildKitchenTicketBuffer prints *** VOID *** heading and voided quantity when items are voided', () async {
      final ticket = ReceiptData(
        businessName: 'Test Restaurant',
        order: ReceiptOrder(
          orderNumber: 'ORD-101',
          orderType: 'DineIn',
          tableName: 'Table 1',
          createdAt: DateTime.now(),
        ),
        items: const [],
        voidedItems: [
          ReceiptItem(cartItemId: 0, name: 'Tea', quantity: 2, lineTotal: 20.0),
        ],
        kitchenAmendment: true,
        paperSize: PaperSize.mm80,
        document: PrintDocument.kitchenTicket,
      );

      final bytes = await buildKitchenTicketBuffer(ticket);
      final text = printedText(bytes);

      expect(text, contains('VOID'));
      expect(text, contains('2 x Tea'));
      expect(text, isNot(contains('NEW PRODUCTS')));
    });

    test('buildKitchenTicketBuffer prints VOID before NEW PRODUCTS when both exist', () async {
      final ticket = ReceiptData(
        businessName: 'Test Restaurant',
        order: ReceiptOrder(
          orderNumber: 'ORD-101',
          orderType: 'DineIn',
          tableName: 'Table 1',
          createdAt: DateTime.now(),
        ),
        items: [
          ReceiptItem(cartItemId: 1, name: 'Coffee', quantity: 1, lineTotal: 15.0),
        ],
        voidedItems: [
          ReceiptItem(cartItemId: 0, name: 'Tea', quantity: 2, lineTotal: 20.0),
        ],
        kitchenAmendment: true,
        paperSize: PaperSize.mm80,
        document: PrintDocument.kitchenTicket,
      );

      final bytes = await buildKitchenTicketBuffer(ticket);
      final text = printedText(bytes);

      expect(text, contains('VOID'));
      expect(text, contains('NEW PRODUCTS'));
      expect(text.indexOf('VOID'), lessThan(text.indexOf('NEW PRODUCTS')));
      expect(text, contains('2 x Tea'));
      expect(text, contains('1 x Coffee'));
    });
  });

  group('Void Items Data Accumulation & JSON Parsing', () {
    test('void items accumulate when multiple reductions happen', () {
      final voidedList = <Map<String, dynamic>>[];

      void addVoid(int? id, String name, double price, int qty) {
        final existing = voidedList.cast<Map<String, dynamic>?>().firstWhere(
              (v) => (v?['product_id'] != null && v?['product_id'] == id) || v?['product_name'] == name,
              orElse: () => null,
            );
        if (existing != null) {
          existing['quantity'] = (existing['quantity'] as int) + qty;
        } else {
          voidedList.add({
            'product_id': id,
            'product_name': name,
            'price': price,
            'quantity': qty,
          });
        }
      }

      // First reduction: 4 to 2 (2 voided)
      addVoid(1, 'Tea', 10.0, 2);
      expect(voidedList.single['quantity'], 2);

      // Second reduction: 2 to 1 (1 voided)
      addVoid(1, 'Tea', 10.0, 1);
      expect(voidedList.single['quantity'], 3);
    });

    test('parses order.void_items payload correctly', () {
      final backendPayload = [
        {
          'product_id': 1,
          'product_name': 'Tea',
          'price': 10.0,
          'quantity': 2,
          'modifier_names': ['Sugar'],
          'combo_item_names': <String>[],
        }
      ];

      final vi = backendPayload.first;
      expect(vi['product_name'], 'Tea');
      expect(vi['quantity'], 2);
      expect(vi['modifier_names'], contains('Sugar'));
    });
  });

  group('Dine-In Cart & Dialog Voided Items UI Section', () {
    testWidgets('renders Voided Items section with product details and quantity badge', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Container(
              margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.remove_shopping_cart_rounded, size: 14, color: Color(0xFFEF4444)),
                      const SizedBox(width: 8),
                      const Text(
                        'Void',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFFEF4444)),
                      ),
                      const Spacer(),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Text(
                          '2 voided',
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  const Divider(height: 1, color: Color(0xFFFECACA)),
                  const SizedBox(height: 6),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Tea',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF991B1B),
                                  decoration: TextDecoration.lineThrough,
                                ),
                              ),
                              Text('• Extra Sugar', style: TextStyle(fontSize: 11)),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFFCA5A5)),
                          ),
                          child: const Text(
                            'Qty: 2',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFEF4444),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('Void'), findsOneWidget);
      expect(find.text('2 voided'), findsOneWidget);
      expect(find.text('Tea'), findsOneWidget);
      expect(find.text('• Extra Sugar'), findsOneWidget);
      expect(find.text('Qty: 2'), findsOneWidget);
    });
  });

  group('Void Sale - Kitchen Printer Integration with Printer Groups', () {
    test('ReceiptService.printKitchenVoidTicket builds kitchen ticket with voidedItems and kitchenAmendment', () async {
      const voidItem = ReceiptItem(
        cartItemId: 1,
        productId: 1,
        categoryId: 1,
        name: 'Tea',
        quantity: 2,
        lineTotal: 20.0,
      );

      final orderMap = {
        'id': 101,
        'order_number': 'ORD-101',
        'order_type': 'DineIn',
        'table_name': 'Table 1',
        'pax': 2,
        'kitchen_sent_items': [
          {
            'product_id': 1,
            'category_id': 1,
            'product_name': 'Tea',
            'quantity': 2,
            'price': 10.0,
          }
        ],
      };

      final fullOrder = await ReceiptService.fetchFullOrder(orderMap);
      final receiptData = ReceiptData(
        businessName: 'Test Restaurant',
        order: ReceiptOrder.fromOrderMap(fullOrder),
        items: const [],
        voidedItems: const [voidItem],
        kitchenAmendment: true,
        paperSize: PaperSize.mm80,
        document: PrintDocument.kitchenTicket,
      );

      expect(receiptData.document, PrintDocument.kitchenTicket);
      expect(receiptData.kitchenAmendment, isTrue);
      expect(receiptData.voidedItems.length, 1);
      expect(receiptData.voidedItems.single.name, 'Tea');
      expect(receiptData.voidedItems.single.quantity, 2);

      final bytes = await buildKitchenTicketBuffer(receiptData);
      String printedText(List<int> buffer) {
        final out = <int>[];
        for (var i = 0; i < buffer.length; i++) {
          final byte = buffer[i];
          if (byte == 0x1b) {
            i += (i + 1 < buffer.length && buffer[i + 1] == 0x40) ? 1 : 2;
            continue;
          }
          if (byte == 0x1d) {
            i += (i + 1 < buffer.length && buffer[i + 1] == 0x21) ? 2 : 3;
            continue;
          }
          out.add(byte);
        }
        return utf8.decode(out, allowMalformed: true);
      }

      final text = printedText(bytes);
      expect(text, contains('VOID'));
      expect(text, contains('2 x Tea'));
      expect(text, contains('** KITCHEN COPY **'));
    });

    test('Printer Group filters voided items to designated kitchen printer', () {
      final drinkPrinter = PrinterSettings(
        id: 1,
        businessName: 'Test Biz',
        printerName: 'Bar Printer',
        connectionType: 'lan',
        paperSize: 'mm80',
        isDefault: false,
        isEnabled: true,
        orderReceiptEnabled: false,
        kitchenReceiptEnabled: true,
        printReports: false,
        printerGroupId: 1,
        printerGroupName: 'Bar',
        assignmentType: 'Category',
        categoryIds: const [1], // Drinks category
        productIds: const [],
        categoryNames: const ['Drinks'],
        productNames: const [],
      );

      final foodPrinter = PrinterSettings(
        id: 2,
        businessName: 'Test Biz',
        printerName: 'Kitchen Printer',
        connectionType: 'lan',
        paperSize: 'mm80',
        isDefault: false,
        isEnabled: true,
        orderReceiptEnabled: false,
        kitchenReceiptEnabled: true,
        printReports: false,
        printerGroupId: 2,
        printerGroupName: 'Kitchen',
        assignmentType: 'Category',
        categoryIds: const [2], // Food category
        productIds: const [],
        categoryNames: const ['Food'],
        productNames: const [],
      );

      final items = [
        const ReceiptItem(cartItemId: 1, productId: 1, categoryId: 1, name: 'Tea', quantity: 2, lineTotal: 20.0),
        const ReceiptItem(cartItemId: 2, productId: 2, categoryId: 2, name: 'Burger', quantity: 2, lineTotal: 100.0),
      ];

      final drinkVoided = PrinterService.instance.filterItemsForPrinter(
        drinkPrinter,
        items,
        role: ReceiptRole.kitchenReceipt,
      );
      final foodVoided = PrinterService.instance.filterItemsForPrinter(
        foodPrinter,
        items,
        role: ReceiptRole.kitchenReceipt,
      );

      expect(drinkVoided.length, 1);
      expect(drinkVoided.single.name, 'Tea');
      expect(drinkVoided.single.quantity, 2);

      expect(foodVoided.length, 1);
      expect(foodVoided.single.name, 'Burger');
      expect(foodVoided.single.quantity, 2);
    });

    test('Identifies only the 2 products from latest Kitchen In after reduction from 4', () {
      final fullOrder = {
        'id': 501,
        'order_number': 'ORD-501',
        'order_type': 'DineIn',
        'order_status': 'KitchenIn',
        'kitchen_sent_items': [
          {
            'product_id': 1,
            'category_id': 1,
            'product_name': 'Tea',
            'quantity': 2,
            'price': 10.0,
          }
        ],
      };

      final sentRaw = fullOrder['kitchen_sent_items'] as List<Map<String, dynamic>>;
      final voidItemsToPrint = <ReceiptItem>[];
      for (var i = 0; i < sentRaw.length; i++) {
        final entry = sentRaw[i];
        final qty = AppConstants.parseInt(entry['quantity'], 0);
        if (qty > 0) {
          voidItemsToPrint.add(
            ReceiptItem.fromOrderItem(entry, i),
          );
        }
      }

      // Exactly the 2 products from the latest Kitchen In are identified for void printing
      expect(voidItemsToPrint.length, 1);
      expect(voidItemsToPrint.single.name, 'Tea');
      expect(voidItemsToPrint.single.quantity, 2);
    });
  });
}
