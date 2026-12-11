import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/models/printer_group_model.dart';
import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/receipt_routing_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/screens/printers_screen.dart';
import 'package:flutter_frontend/services/printer_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    PrinterSqlite.useInMemoryOnlyForTests = true;
    await PrinterSqlite.instance.resetForTests();
  });

  tearDown(() async {
    await PrinterSqlite.instance.resetForTests();
    PrinterSqlite.useInMemoryOnlyForTests = false;
  });

  group('PrinterGroupModel Tests', () {
    test('parses Category-based PrinterGroup from JSON correctly', () {
      final json = {
        'id': 1,
        'business_id': '100',
        'name': 'Hot Kitchen',
        'assignment_type': 'Category',
        'category_ids': [10, 20],
        'category_names': ['Burgers', 'Pizzas'],
        'product_ids': [],
        'product_names': [],
        'description': 'Main kitchen printer',
      };

      final group = PrinterGroupModel.fromJson(json);
      expect(group.id, 1);
      expect(group.name, 'Hot Kitchen');
      expect(group.assignmentType, 'Category');
      expect(group.isCategoryBased, isTrue);
      expect(group.isProductBased, isFalse);
      expect(group.categoryIds, [10, 20]);
      expect(group.categoryNames, ['Burgers', 'Pizzas']);
      expect(group.itemCount, 2);
      expect(group.summaryLabel, '2 Categories');

      final serialized = group.toJson();
      expect(serialized['id'], 1);
      expect(serialized['assignment_type'], 'Category');
      expect(serialized['category_ids'], [10, 20]);
    });

    test('parses Product-based PrinterGroup from JSON correctly', () {
      final json = {
        'id': 2,
        'business_id': '100',
        'name': 'Bar / Drinks',
        'assignment_type': 'Product',
        'category_ids': [],
        'category_names': [],
        'product_ids': [101, 102, 103],
        'product_names': ['Coke', 'Lemonade', 'Iced Tea'],
        'description': 'Bar station',
      };

      final group = PrinterGroupModel.fromJson(json);
      expect(group.id, 2);
      expect(group.name, 'Bar / Drinks');
      expect(group.assignmentType, 'Product');
      expect(group.isCategoryBased, isFalse);
      expect(group.isProductBased, isTrue);
      expect(group.productIds, [101, 102, 103]);
      expect(group.productNames, ['Coke', 'Lemonade', 'Iced Tea']);
      expect(group.itemCount, 3);
      expect(group.summaryLabel, '3 Products');
    });
  });

  group('PrinterSettings with Printer Group Integration', () {
    test('hasItemFilter logic', () {
      const defaultPrinter = PrinterSettings(
        id: 1,
        businessName: 'Cafe',
        printerName: 'Front Receipt Printer',
        connectionType: 'lan',
      );
      expect(defaultPrinter.hasItemFilter, isFalse);

      final groupPrinter = defaultPrinter.copyWith(
        printerGroupId: 5,
        printerGroupName: 'Kitchen Pass',
        assignmentType: 'Category',
        categoryIds: [1, 2],
      );
      expect(groupPrinter.hasItemFilter, isTrue);
      expect(groupPrinter.printerGroupId, 5);
      expect(groupPrinter.printerGroupName, 'Kitchen Pass');
      expect(groupPrinter.assignmentType, 'Category');
      expect(groupPrinter.categoryIds, [1, 2]);
    });

    test('serializes and deserializes printer group properties', () {
      final printer = const PrinterSettings(
        id: 3,
        businessName: 'My Bistro',
        printerName: 'Grill Printer',
        connectionType: 'lan',
        ipAddress: '192.168.1.120',
        port: 9100,
        printerGroupId: 8,
        printerGroupName: 'Grill Station',
        assignmentType: 'Product',
        productIds: [50, 51],
      );

      final map = printer.toJson();
      expect(map['printer_group_id'], 8);
      expect(map['printer_group_name'], 'Grill Station');
      expect(map['assignment_type'], 'Product');
      expect(map['product_ids'], [50, 51]);

      final restored = PrinterSettings.fromJson(map);
      expect(restored.id, 3);
      expect(restored.printerGroupId, 8);
      expect(restored.printerGroupName, 'Grill Station');
      expect(restored.assignmentType, 'Product');
      expect(restored.productIds, [50, 51]);
      expect(restored.hasItemFilter, isTrue);
    });
  });

  group('ReceiptItem Category & Product ID parsing', () {
    test('parses product_id and category_id from order item map', () {
      final raw = {
        'id': 12,
        'product_id': 105,
        'category_id': 15,
        'product_name': 'Chicken Burger',
        'quantity': 2,
        'price': 8.50,
      };

      final item = ReceiptItem.fromOrderItem(raw, 0);
      expect(item.cartItemId, 12);
      expect(item.productId, 105);
      expect(item.categoryId, 15);
      expect(item.name, 'Chicken Burger');
      expect(item.quantity, 2);
      expect(item.lineTotal, 17.0);
    });
  });

  group('PrinterService.filterItemsForPrinter Routing Logic', () {
    final itemBurger = const ReceiptItem(
      cartItemId: 1,
      productId: 101,
      categoryId: 10, // Category 10: Mains
      name: 'Classic Burger',
      quantity: 1,
      lineTotal: 10.0,
    );
    final itemPizza = const ReceiptItem(
      cartItemId: 2,
      productId: 102,
      categoryId: 10, // Category 10: Mains
      name: 'Margherita Pizza',
      quantity: 1,
      lineTotal: 12.0,
    );
    final itemCoke = const ReceiptItem(
      cartItemId: 3,
      productId: 201,
      categoryId: 20, // Category 20: Beverages
      name: 'Coca Cola',
      quantity: 2,
      lineTotal: 6.0,
    );
    final itemIceCream = const ReceiptItem(
      cartItemId: 4,
      productId: 301,
      categoryId: 30, // Category 30: Desserts
      name: 'Vanilla Ice Cream',
      quantity: 1,
      lineTotal: 4.5,
    );

    final allOrderItems = [itemBurger, itemPizza, itemCoke, itemIceCream];

    test('Printer with NO group assigned prints all items (default behaviour)', () {
      const printer = PrinterSettings(
        id: 1,
        printerName: 'Receipt Printer',
        connectionType: 'lan',
      );

      final filtered = PrinterService.instance.filterItemsForPrinter(printer, allOrderItems);
      expect(filtered.length, 4);
      expect(filtered, equals(allOrderItems));
    });

    test('Category-based printer prints only products matching configured categories', () {
      final kitchenPrinter = const PrinterSettings(
        id: 2,
        printerName: 'Kitchen Printer',
        connectionType: 'lan',
        printerGroupId: 1,
        printerGroupName: 'Hot Kitchen',
        assignmentType: 'Category',
        categoryIds: [10], // Only Mains
      );

      final filtered = PrinterService.instance.filterItemsForPrinter(kitchenPrinter, allOrderItems);
      expect(filtered.length, 2);
      expect(filtered.map((i) => i.name).toList(), ['Classic Burger', 'Margherita Pizza']);
    });

    test('Product-based printer prints only products matching configured product IDs', () {
      final barPrinter = const PrinterSettings(
        id: 3,
        printerName: 'Bar Printer',
        connectionType: 'lan',
        printerGroupId: 2,
        printerGroupName: 'Bar Station',
        assignmentType: 'Product',
        productIds: [201], // Only Coca Cola
      );

      final filtered = PrinterService.instance.filterItemsForPrinter(barPrinter, allOrderItems);
      expect(filtered.length, 1);
      expect(filtered.first.name, 'Coca Cola');
      expect(filtered.first.productId, 201);
    });

    test('Returns empty list when order contains no items matching the printer group', () {
      final dessertPrinter = const PrinterSettings(
        id: 4,
        printerName: 'Dessert Station',
        connectionType: 'lan',
        printerGroupId: 3,
        printerGroupName: 'Desserts Only',
        assignmentType: 'Category',
        categoryIds: [99], // Category 99 not in order
      );

      final filtered = PrinterService.instance.filterItemsForPrinter(dessertPrinter, allOrderItems);
      expect(filtered, isEmpty);
    });

    test('Multiple printers route disjoint items without duplication', () {
      final kitchenPrinter = const PrinterSettings(
        id: 10,
        printerName: 'Hot Kitchen Printer',
        connectionType: 'lan',
        printerGroupId: 1,
        printerGroupName: 'Hot Food',
        assignmentType: 'Category',
        categoryIds: [10], // Mains
      );

      final barPrinter = const PrinterSettings(
        id: 20,
        printerName: 'Drink Bar Printer',
        connectionType: 'lan',
        printerGroupId: 2,
        printerGroupName: 'Drinks',
        assignmentType: 'Category',
        categoryIds: [20], // Beverages
      );

      final kitchenItems = PrinterService.instance.filterItemsForPrinter(kitchenPrinter, allOrderItems);
      final barItems = PrinterService.instance.filterItemsForPrinter(barPrinter, allOrderItems);

      expect(kitchenItems.map((i) => i.name).toList(), ['Classic Burger', 'Margherita Pizza']);
      expect(barItems.map((i) => i.name).toList(), ['Coca Cola']);

      // Ensure no intersection
      final kitchenIds = kitchenItems.map((i) => i.productId).toSet();
      final barIds = barItems.map((i) => i.productId).toSet();
      expect(kitchenIds.intersection(barIds), isEmpty);
    });

    test('USB printers can be assigned a Printer Group and filter items locally', () {
      final usbKitchenPrinter = const PrinterSettings(
        id: 30,
        printerName: 'USB Kitchen Printer',
        connectionType: 'usb',
        usbDeviceKey: 'usb:04b8:0e15',
        printerGroupId: 7,
        printerGroupName: 'Kitchen USB',
        assignmentType: 'Category',
        categoryIds: [10, 30], // Mains and Desserts
      );

      final filtered = PrinterService.instance.filterItemsForPrinter(usbKitchenPrinter, allOrderItems);
      expect(filtered.length, 3);
      expect(filtered.map((i) => i.name).toList(), [
        'Classic Burger',
        'Margherita Pizza',
        'Vanilla Ice Cream',
      ]);

      // Order Receipt role ignores Printer Group on both USB and LAN printers
      final orderRoleUsb = PrinterService.instance.filterItemsForPrinter(
        usbKitchenPrinter,
        allOrderItems,
        role: ReceiptRole.orderReceipt,
      );
      expect(orderRoleUsb, equals(allOrderItems));
    });
  });

  group('applyServerLanPrinters Preservation & Synchronization', () {
    test('updates LAN printers with printer group details while preserving USB printers', () async {
      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([
          {
            'id': 1,
            'printer_name': 'Local USB Thermal',
            'connection_type': 'usb',
            'printer_group_id': 3,
            'printer_group_name': 'Local USB Group',
            'assignment_type': 'Category',
            'category_ids': [5],
            'product_ids': [],
          },
          {
            'id': 2,
            'printer_name': 'Old LAN Printer',
            'connection_type': 'lan',
            'ip_address': '192.168.1.50',
            'port': 9100,
          }
        ]),
        'printer_settings_next_id': 2,
        'printer_receipt_flags_migrated': true,
      });

      final serverPrinters = [
        {
          'id': 2,
          'printer_name': 'Old LAN Printer (Synced)',
          'connection_type': 'lan',
          'ip_address': '192.168.1.50',
          'port': 9100,
          'printer_group_id': 10,
          'printer_group_name': 'Hot Kitchen Synced',
          'assignment_type': 'Category',
          'category_ids': [10, 11],
          'product_ids': [],
        },
        {
          'id': 3,
          'printer_name': 'New LAN Bar',
          'connection_type': 'lan',
          'ip_address': '192.168.1.60',
          'port': 9100,
          'printer_group_id': 12,
          'printer_group_name': 'Bar Products',
          'assignment_type': 'Product',
          'category_ids': [],
          'product_ids': [101, 102],
        },
      ];

      await PrinterService.instance.applyServerLanPrinters(serverPrinters);

      final all = await PrinterService.instance.list();
      expect(all.length, 3);

      final usb = all.firstWhere((p) => p.connectionType == 'usb');
      expect(usb.id, 1);
      expect(usb.printerName, 'Local USB Thermal');
      expect(usb.printerGroupId, 3);
      expect(usb.printerGroupName, 'Local USB Group');

      final syncedLan = all.firstWhere((p) => p.id == 2);
      expect(syncedLan.printerName, 'Old LAN Printer (Synced)');
      expect(syncedLan.printerGroupId, 10);
      expect(syncedLan.printerGroupName, 'Hot Kitchen Synced');
      expect(syncedLan.assignmentType, 'Category');
      expect(syncedLan.categoryIds, [10, 11]);

      final newLan = all.firstWhere((p) => p.id == 3);
      expect(newLan.printerName, 'New LAN Bar');
      expect(newLan.printerGroupId, 12);
      expect(newLan.assignmentType, 'Product');
      expect(newLan.productIds, [101, 102]);
    });
  });

  group('Admin Panel Printer Groups Fetch, SharedPreferences Persistence & USB+LAN Dispatch', () {
    setUp(() {
      GoogleFonts.config.allowRuntimeFetching = false;
      PrinterService.instance.resetMigrationCache();
      PrinterService.instance.resetPrinterGroupsCache();
      PrinterService.instance.sendReceiptOverride = null;
    });

    tearDown(() {
      PrinterService.instance.sendReceiptOverride = null;
      PrinterService.instance.resetPrinterGroupsCache();
    });

    test('fetchPrinterGroups parses backend printer_groups payload, saves to SharedPreferences, and refreshes USB & LAN printers', () async {
      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([
          {
            'id': 1,
            'printer_name': 'USB Kitchen',
            'connection_type': 'usb',
            'printer_group_id': 11,
            'printer_group_name': 'Old Name',
            'assignment_type': 'Category',
            'category_ids': [1],
            'product_ids': [],
          },
          {
            'id': 2,
            'printer_name': 'LAN Bar',
            'connection_type': 'lan',
            'ip_address': '192.168.1.90',
            'port': 9100,
            'printer_group_id': 12,
            'printer_group_name': 'Old Bar',
            'assignment_type': 'Product',
            'category_ids': [],
            'product_ids': [50],
          },
        ]),
        'printer_settings_next_id': 2,
        'printer_receipt_flags_migrated': true,
      });

      PrinterService.instance.client = MockClient((req) async {
        if (req.url.path.endsWith('/api/printer-groups')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'printer_groups': [
                {
                  'id': 11,
                  'business_id': '100',
                  'name': 'Hot Kitchen Updated',
                  'assignment_type': 'Category',
                  'category_ids': [10, 11],
                  'category_names': ['Starters', 'Mains'],
                  'product_ids': [],
                  'product_names': [],
                },
                {
                  'id': 12,
                  'business_id': '100',
                  'name': 'Drinks Bar Updated',
                  'assignment_type': 'Product',
                  'category_ids': [],
                  'category_names': [],
                  'product_ids': [201, 202],
                  'product_names': ['Mojito', 'Coke'],
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"success": true}', 200);
      });

      final groups = await PrinterService.instance.fetchPrinterGroups(forceRefresh: true);
      expect(groups.length, 2);
      expect(groups[0].name, 'Hot Kitchen Updated');
      expect(groups[0].categoryNames, ['Starters', 'Mains']);
      expect(groups[1].name, 'Drinks Bar Updated');
      expect(groups[1].productNames, ['Mojito', 'Coke']);

      // Verify both USB and LAN saved printers in SharedPreferences were refreshed with latest group rules
      final savedPrinters = await PrinterService.instance.list();
      final usb = savedPrinters.firstWhere((p) => p.connectionType == 'usb');
      expect(usb.printerGroupName, 'Hot Kitchen Updated');
      expect(usb.categoryIds, [10, 11]);
      expect(usb.categoryNames, ['Starters', 'Mains']);

      final lan = savedPrinters.firstWhere((p) => p.connectionType == 'lan');
      expect(lan.printerGroupName, 'Drinks Bar Updated');
      expect(lan.productIds, [201, 202]);
      expect(lan.productNames, ['Mojito', 'Coke']);
    });

    test('create & update persist Printer Group in SharedPreferences and print filters items for BOTH USB and LAN printers', () async {
      SharedPreferences.setMockInitialValues({
        'printer_receipt_flags_migrated': true,
      });

      PrinterService.instance.client = MockClient((req) async {
        return http.Response('{"success": true}', 200);
      });

      // 1. Add a USB printer assigned to Category group (Category 10: Mains)
      final createUsbRes = await PrinterService.instance.create(
        printerName: 'USB Kitchen Printer',
        connectionType: 'usb',
        usbDeviceKey: 'usb:04b8:0202',
        printerGroupId: 11,
        printerGroupName: 'Hot Kitchen',
        assignmentType: 'Category',
        categoryIds: [10],
        categoryNames: ['Mains'],
      );
      expect(createUsbRes.success, isTrue);

      // 2. Add a LAN printer assigned to Product group (Product 201: Cola)
      final createLanRes = await PrinterService.instance.create(
        printerName: 'LAN Bar Printer',
        connectionType: 'lan',
        ipAddress: '192.168.1.55',
        port: 9100,
        printerGroupId: 12,
        printerGroupName: 'Bar Drinks',
        assignmentType: 'Product',
        productIds: [201],
        productNames: ['Cola'],
      );
      expect(createLanRes.success, isTrue);

      // 3. Add a LAN printer assigned to a non-matching category (Category 99)
      final createUnmatchedRes = await PrinterService.instance.create(
        printerName: 'LAN Bakery Printer',
        connectionType: 'lan',
        ipAddress: '192.168.1.56',
        port: 9100,
        printerGroupId: 13,
        printerGroupName: 'Bakery',
        assignmentType: 'Category',
        categoryIds: [99],
        categoryNames: ['Bakery'],
      );
      expect(createUnmatchedRes.success, isTrue);

      // Verify raw SharedPreferences JSON contains the saved Printer Groups for both USB and LAN
      final prefs = await SharedPreferences.getInstance();
      final rawJson = prefs.getString('printer_settings');
      expect(rawJson, isNotNull);
      final decoded = jsonDecode(rawJson!) as List;
      expect(decoded.length, 3);
      expect(decoded[0]['connection_type'], 'usb');
      expect(decoded[0]['printer_group_id'], 11);
      expect(decoded[0]['category_ids'], [10]);
      expect(decoded[1]['connection_type'], 'lan');
      expect(decoded[1]['printer_group_id'], 12);
      expect(decoded[1]['product_ids'], [201]);

      // 4. Intercept print payloads and dispatch a mixed order to both USB and LAN printers
      final dispatched = <String, List<String>>{};
      PrinterService.instance.sendReceiptOverride = (printer, receipt) async {
        dispatched['${printer.connectionType}:${printer.printerName}'] =
            receipt.items.map((i) => i.name).toList();
      };

      final receiptData = ReceiptData(
        businessName: 'Test Diner',
        order: const ReceiptOrder(orderNumber: 'ORD-100', total: 35.0),
        items: const [
          ReceiptItem(cartItemId: 1, productId: 101, categoryId: 10, name: 'Grilled Burger', quantity: 1, lineTotal: 15.0),
          ReceiptItem(cartItemId: 2, productId: 102, categoryId: 10, name: 'Margherita Pizza', quantity: 1, lineTotal: 15.0),
          ReceiptItem(cartItemId: 3, productId: 201, categoryId: 20, name: 'Cola', quantity: 1, lineTotal: 5.0),
        ],
      );

      final printResult = await PrinterService.instance.printKitchenReceipt(receiptData);
      expect(printResult.success, isTrue);

      // USB printer got ONLY Category 10 items
      expect(dispatched['usb:USB Kitchen Printer'], ['Grilled Burger', 'Margherita Pizza']);
      // LAN printer got ONLY Product 201 item
      expect(dispatched['lan:LAN Bar Printer'], ['Cola']);
      // Bakery printer (Category 99) was skipped — no empty ticket printed
      expect(dispatched.containsKey('lan:LAN Bakery Printer'), isFalse);

      // 5. Order Receipt MUST ignore Printer Group configurations and print ALL
      //    products on every enabled Order Receipt printer (USB and LAN alike),
      //    including printers whose Printer Group matches no items in the order.
      dispatched.clear();
      final orderResult = await PrinterService.instance.printOrderReceipt(receiptData);
      expect(orderResult.success, isTrue);
      expect(
        dispatched['usb:USB Kitchen Printer'],
        ['Grilled Burger', 'Margherita Pizza', 'Cola'],
      );
      expect(
        dispatched['lan:LAN Bar Printer'],
        ['Grilled Burger', 'Margherita Pizza', 'Cola'],
      );
      expect(
        dispatched['lan:LAN Bakery Printer'],
        ['Grilled Burger', 'Margherita Pizza', 'Cola'],
      );

      // Same check via generic printReceipt(document: PrintDocument.receipt)
      dispatched.clear();
      final genericOrderRes = await PrinterService.instance.printReceipt(
        receiptData.copyWith(document: PrintDocument.receipt),
      );
      expect(genericOrderRes.success, isTrue);
      expect(
        dispatched['usb:USB Kitchen Printer'],
        ['Grilled Burger', 'Margherita Pizza', 'Cola'],
      );
      expect(
        dispatched['lan:LAN Bar Printer'],
        ['Grilled Burger', 'Margherita Pizza', 'Cola'],
      );
      expect(
        dispatched['lan:LAN Bakery Printer'],
        ['Grilled Burger', 'Margherita Pizza', 'Cola'],
      );

      // 6. Edit the USB printer to switch to Product group 12 (Cola) and verify
      //    Kitchen Receipt filters to ONLY Cola while Order Receipt still prints ALL products.
      final usbPrinter = (await PrinterService.instance.list())
          .firstWhere((p) => p.connectionType == 'usb');
      final editRes = await PrinterService.instance.update(
        id: usbPrinter.id,
        printerName: usbPrinter.printerName,
        connectionType: 'usb',
        usbDeviceKey: usbPrinter.usbDeviceKey,
        printerGroupId: 12,
        printerGroupName: 'Bar Drinks',
        assignmentType: 'Product',
        productIds: [201],
        productNames: ['Cola'],
      );
      expect(editRes.success, isTrue);

      dispatched.clear();
      await PrinterService.instance.printKitchenReceipt(receiptData);
      expect(dispatched['usb:USB Kitchen Printer'], ['Cola']);
      expect(dispatched['lan:LAN Bar Printer'], ['Cola']);
      expect(dispatched.containsKey('lan:LAN Bakery Printer'), isFalse);

      dispatched.clear();
      await PrinterService.instance.printOrderReceipt(receiptData);
      expect(
        dispatched['usb:USB Kitchen Printer'],
        ['Grilled Burger', 'Margherita Pizza', 'Cola'],
      );
      expect(
        dispatched['lan:LAN Bar Printer'],
        ['Grilled Burger', 'Margherita Pizza', 'Cola'],
      );
      expect(
        dispatched['lan:LAN Bakery Printer'],
        ['Grilled Burger', 'Margherita Pizza', 'Cola'],
      );
    });

    testWidgets('Add Printer screen fetches and displays Admin Panel Printer Groups and details', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({
        'printer_receipt_flags_migrated': true,
      });

      PrinterService.instance.client = MockClient((req) async {
        if (req.url.path.endsWith('/api/printer-groups')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'printer_groups': [
                {
                  'id': 7,
                  'business_id': '100',
                  'name': 'Grill Station',
                  'assignment_type': 'Category',
                  'category_ids': [10, 11],
                  'category_names': ['Starters', 'Burgers'],
                  'product_ids': [],
                  'product_names': [],
                  'description': 'Prints grill & burger orders',
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"success": true}', 200);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: PrintersScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Open Add Printer screen
      await tester.tap(find.text('Add printer').first);
      await tester.pumpAndSettle();

      // Verify Admin Panel Printer Group is rendered with a checkbox, select it, and verify details
      final grillText = find.text('Grill Station');
      expect(grillText, findsOneWidget);
      expect(find.byType(Checkbox), findsOneWidget);
      await tester.ensureVisible(grillText);
      await tester.tap(grillText);
      await tester.pumpAndSettle();

      // Verify full group details are shown (assignment type, category tags, description)
      expect(find.textContaining('Category Assignment'), findsOneWidget);
      expect(find.text('Starters'), findsOneWidget);
      expect(find.text('Burgers'), findsOneWidget);
      expect(find.text('Prints grill & burger orders'), findsOneWidget);
    });

    testWidgets('Add Printer shows USB/LAN toggle and switches configuration fields; Edit Printer hides the toggle', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([
          {
            'id': 5,
            'printer_name': 'Main LAN Counter',
            'connection_type': 'lan',
            'ip_address': '192.168.1.88',
            'port': 9100,
          },
        ]),
        'printer_settings_next_id': 6,
        'printer_receipt_flags_migrated': true,
      });

      PrinterService.instance.client = MockClient((req) async {
        return http.Response('{"success": true, "printer_groups": []}', 200);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: PrintersScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Click Add Printer -> Toggle is shown, defaults to USB Printer fields
      await tester.tap(find.text('Add printer').first);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('printer_connection_type_toggle')), findsOneWidget);
      expect(find.text('USB Printer'), findsOneWidget);
      expect(find.text('LAN Printer'), findsOneWidget);
      expect(find.text('Detected USB Printer'), findsOneWidget);
      expect(find.text('IP address'), findsNothing);

      // 2. Switch toggle to LAN Printer -> LAN fields appear, USB fields disappear
      await tester.tap(find.byKey(const Key('connection_toggle_lan')));
      await tester.pumpAndSettle();

      expect(find.text('Printer name'), findsOneWidget);
      expect(find.text('IP address'), findsOneWidget);
      expect(find.text('Port'), findsOneWidget);
      expect(find.text('Detected USB Printer'), findsNothing);

      // Switch back to USB Printer -> USB fields reappear, LAN fields disappear
      await tester.tap(find.byKey(const Key('connection_toggle_usb')));
      await tester.pumpAndSettle();

      expect(find.text('Detected USB Printer'), findsOneWidget);
      expect(find.text('IP address'), findsNothing);

      // Go back to printer list
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();

      // 3. Click Edit on existing LAN printer -> Toggle MUST NOT show, LAN fields shown
      await tester.tap(find.text('Edit').first);
      await tester.pumpAndSettle();

      expect(find.text('Edit Printer'), findsOneWidget);
      expect(find.byKey(const Key('printer_connection_type_toggle')), findsNothing);
      expect(find.byKey(const Key('connection_toggle_usb')), findsNothing);
      expect(find.byKey(const Key('connection_toggle_lan')), findsNothing);
      expect(find.text('IP address'), findsOneWidget);
      expect(find.text('Port'), findsOneWidget);
    });

    testWidgets('Add Printer and Edit Printer use full-width left/right split layout without horizontal scroll', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([
          {
            'id': 9,
            'printer_name': 'Kitchen LAN',
            'connection_type': 'lan',
            'ip_address': '192.168.1.99',
            'port': 9100,
          },
        ]),
        'printer_settings_next_id': 10,
        'printer_receipt_flags_migrated': true,
      });

      PrinterService.instance.client = MockClient((req) async {
        return http.Response('{"success": true, "printer_groups": []}', 200);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: PrintersScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Add Printer — verify full-width side-by-side Left & Right sections
      await tester.tap(find.text('Add printer').first);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('printer_form_split_row')), findsOneWidget);
      expect(find.text('Hardware & Routing'), findsOneWidget);
      expect(find.text('Receipt Branding & Store Details'), findsOneWidget);

      final addLeftRect = tester.getRect(find.byKey(const Key('printer_form_left_section')));
      final addRightRect = tester.getRect(find.byKey(const Key('printer_form_right_section')));
      expect(addRightRect.left, greaterThanOrEqualTo(addLeftRect.right));
      // Full-width check (1280px screen minus 48px horizontal padding = 1232px)
      expect(addRightRect.right - addLeftRect.left, greaterThan(1100));

      // Verify no horizontal scroll container exists in Add Printer
      final horizontalScrollViewsAdd = tester
          .widgetList<SingleChildScrollView>(find.byType(SingleChildScrollView))
          .where((s) => s.scrollDirection == Axis.horizontal)
          .toList();
      expect(horizontalScrollViewsAdd, isEmpty);
      final horizontalLayoutScrollablesAdd = tester
          .widgetList<Scrollable>(find.byType(Scrollable))
          .where((s) =>
              s.restorationId != 'editable' &&
              (s.axisDirection == AxisDirection.right ||
                  s.axisDirection == AxisDirection.left))
          .toList();
      expect(horizontalLayoutScrollablesAdd, isEmpty);

      // Go back and open Edit Printer
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit').first);
      await tester.pumpAndSettle();

      // 2. Edit Printer — verify same full-width Left & Right split layout
      expect(find.byKey(const Key('printer_form_split_row')), findsOneWidget);
      final editLeftRect = tester.getRect(find.byKey(const Key('printer_form_left_section')));
      final editRightRect = tester.getRect(find.byKey(const Key('printer_form_right_section')));
      expect(editRightRect.left, greaterThanOrEqualTo(editLeftRect.right));
      expect(editRightRect.right - editLeftRect.left, greaterThan(1100));

      // 3. Narrow screen (<760px) — stacks vertically cleanly without overflow or horizontal scroll
      await tester.binding.setSurfaceSize(const Size(600, 900));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('printer_form_split_row')), findsNothing);
      final narrowLeftRect = tester.getRect(find.byKey(const Key('printer_form_left_section')));
      final narrowRightRect = tester.getRect(find.byKey(const Key('printer_form_right_section')));
      expect(narrowRightRect.top, greaterThanOrEqualTo(narrowLeftRect.bottom));
    });

    test('PrinterSettings supports multiple printerGroups & preserves backwards compatibility', () {
      const group1 = PrinterGroupModel(
        id: 1,
        name: 'Hot Kitchen',
        assignmentType: 'Category',
        categoryIds: [10],
        categoryNames: ['Mains'],
      );
      const group2 = PrinterGroupModel(
        id: 2,
        name: 'Bar Station',
        assignmentType: 'Product',
        productIds: [201],
        productNames: ['Cola'],
      );
      const group3 = PrinterGroupModel(
        id: 3,
        name: 'Dessert Pass',
        assignmentType: 'Category',
        categoryIds: [30],
        categoryNames: ['Desserts'],
      );

      final multiPrinter = const PrinterSettings(
        id: 7,
        printerName: 'Unified Pass Printer',
        connectionType: 'lan',
        ipAddress: '192.168.1.77',
        port: 9100,
        printerGroups: [group1, group2, group3],
        printerGroupId: 1,
        printerGroupName: 'Hot Kitchen',
        assignmentType: 'Category',
        categoryIds: [10],
      );

      expect(multiPrinter.effectivePrinterGroupIds, [1, 2, 3]);
      expect(multiPrinter.hasItemFilter, isTrue);

      final restored = PrinterSettings.fromJson(multiPrinter.toJson());
      expect(restored.effectivePrinterGroups.length, 3);
      expect(
        restored.effectivePrinterGroups.map((g) => g.name).toList(),
        ['Hot Kitchen', 'Bar Station', 'Dessert Pass'],
      );
      expect(restored.printerGroupId, 1);

      // Legacy single-group payload still deserializes seamlessly
      final legacyRestored = PrinterSettings.fromJson({
        'id': 8,
        'printer_name': 'Legacy Kitchen',
        'connection_type': 'usb',
        'printer_group_id': 1,
        'printer_group_name': 'Hot Kitchen',
        'assignment_type': 'Category',
        'category_ids': [10],
      });
      expect(legacyRestored.effectivePrinterGroups.length, 1);
      expect(legacyRestored.effectivePrinterGroups.single.name, 'Hot Kitchen');
      expect(legacyRestored.hasItemFilter, isTrue);
    });

    test('Multi-group kitchen printing dispatches separate kitchen receipts per selected group with group name at top without affecting Order Receipt', () async {
      SharedPreferences.setMockInitialValues({
        'printer_receipt_flags_migrated': true,
      });

      PrinterService.instance.client = MockClient((req) async {
        return http.Response('{"success": true, "printer_groups": []}', 200);
      });

      const groupHot = PrinterGroupModel(
        id: 1,
        name: 'Printer Group 1',
        assignmentType: 'Category',
        categoryIds: [10],
        categoryNames: ['Mains'],
      );
      const groupBar = PrinterGroupModel(
        id: 2,
        name: 'Printer Group 2',
        assignmentType: 'Product',
        productIds: [201],
        productNames: ['Coca Cola'],
      );
      const groupDessert = PrinterGroupModel(
        id: 3,
        name: 'Printer Group 3',
        assignmentType: 'Category',
        categoryIds: [30],
        categoryNames: ['Desserts'],
      );

      final createRes = await PrinterService.instance.create(
        printerName: 'Shared Kitchen Printer',
        connectionType: 'usb',
        usbDeviceKey: 'Shared Kitchen Printer',
        printerGroups: const [groupHot, groupBar, groupDessert],
      );
      expect(createRes.success, isTrue);

      final dispatched = <ReceiptData>[];
      PrinterService.instance.sendReceiptOverride = (printer, payload) async {
        dispatched.add(payload);
      };

      final fullOrderReceipt = ReceiptData(
        businessName: 'Test Bistro',
        order: const ReceiptOrder(
          orderNumber: 'ORD-300',
          orderType: 'DineIn',
          tableName: 'Table 4',
          total: 32.5,
        ),
        items: const [
          ReceiptItem(cartItemId: 1, productId: 101, categoryId: 10, name: 'Classic Burger', quantity: 1, lineTotal: 10.0),
          ReceiptItem(cartItemId: 2, productId: 102, categoryId: 10, name: 'Margherita Pizza', quantity: 1, lineTotal: 12.0),
          ReceiptItem(cartItemId: 3, productId: 201, categoryId: 20, name: 'Coca Cola', quantity: 2, lineTotal: 6.0),
          ReceiptItem(cartItemId: 4, productId: 301, categoryId: 30, name: 'Vanilla Ice Cream', quantity: 1, lineTotal: 4.5),
        ],
      );

      // 1. Kitchen Receipt -> 3 separate kitchen tickets from the SAME printer
      final kRes = await PrinterService.instance.printKitchenReceipt(fullOrderReceipt);
      expect(kRes.success, isTrue);
      expect(dispatched.length, 3);

      expect(dispatched[0].printerGroupName, 'Printer Group 1');
      expect(dispatched[0].items.map((i) => i.name).toList(), ['Classic Burger', 'Margherita Pizza']);
      final esc0 = String.fromCharCodes(await buildKitchenTicketBuffer(dispatched[0]));
      expect(esc0, contains('KITCHEN'));
      expect(esc0, contains('Printer Group 1'));
      expect(esc0.indexOf('Printer Group 1'), lessThan(esc0.indexOf('ORD-300')));

      expect(dispatched[1].printerGroupName, 'Printer Group 2');
      expect(dispatched[1].items.map((i) => i.name).toList(), ['Coca Cola']);
      final esc1 = String.fromCharCodes(await buildKitchenTicketBuffer(dispatched[1]));
      expect(esc1, contains('Printer Group 2'));
      expect(esc1.indexOf('Printer Group 2'), lessThan(esc1.indexOf('ORD-300')));

      expect(dispatched[2].printerGroupName, 'Printer Group 3');
      expect(dispatched[2].items.map((i) => i.name).toList(), ['Vanilla Ice Cream']);
      final esc2 = String.fromCharCodes(await buildKitchenTicketBuffer(dispatched[2]));
      expect(esc2, contains('Printer Group 3'));
      expect(esc2.indexOf('Printer Group 3'), lessThan(esc2.indexOf('ORD-300')));

      // 2. Partial match order (only Mains & Desserts) -> skips empty Printer Group 2
      dispatched.clear();
      final partialOrder = ReceiptData(
        businessName: 'Test Bistro',
        order: const ReceiptOrder(orderNumber: 'ORD-301', total: 26.5),
        items: const [
          ReceiptItem(cartItemId: 1, productId: 101, categoryId: 10, name: 'Classic Burger', quantity: 1, lineTotal: 10.0),
          ReceiptItem(cartItemId: 4, productId: 301, categoryId: 30, name: 'Vanilla Ice Cream', quantity: 1, lineTotal: 4.5),
        ],
      );
      await PrinterService.instance.printKitchenReceipt(partialOrder);
      expect(dispatched.length, 2);
      expect(dispatched.map((d) => d.printerGroupName).toList(), ['Printer Group 1', 'Printer Group 3']);

      // 3. Order Receipt ignores multi-group splitting & group headers; prints 1 full copy
      dispatched.clear();
      final oRes = await PrinterService.instance.printOrderReceipt(fullOrderReceipt);
      expect(oRes.success, isTrue);
      expect(dispatched.length, 1);
      expect(dispatched.single.printerGroupName, isNull);
      expect(dispatched.single.items.length, 4);
      final orderEsc = String.fromCharCodes(await buildReceiptBuffer(dispatched.single));
      expect(orderEsc, isNot(contains('Printer Group 1')));
    });

    testWidgets('POS Printer Settings -> Edit Printer Group allows checkbox multi-select, saves, and maintains selections', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([
          {
            'id': 1,
            'printer_name': 'Pass Thermal USB',
            'connection_type': 'usb',
            'usb_device_key': 'Pass Thermal USB',
            'printer_group_id': 1,
            'printer_group_ids': [1],
          },
        ]),
        'printer_settings_next_id': 2,
        'printer_receipt_flags_migrated': true,
      });

      PrinterService.instance.client = MockClient((req) async {
        if (req.url.path.endsWith('/api/printer-groups')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'printer_groups': [
                {
                  'id': 1,
                  'business_id': '100',
                  'name': 'Hot Kitchen',
                  'assignment_type': 'Category',
                  'category_ids': [10],
                  'category_names': ['Mains'],
                  'product_ids': [],
                  'product_names': [],
                },
                {
                  'id': 2,
                  'business_id': '100',
                  'name': 'Bar Station',
                  'assignment_type': 'Product',
                  'category_ids': [],
                  'category_names': [],
                  'product_ids': [201],
                  'product_names': ['Cola'],
                },
                {
                  'id': 3,
                  'business_id': '100',
                  'name': 'Dessert Counter',
                  'assignment_type': 'Category',
                  'category_ids': [30],
                  'category_names': ['Desserts'],
                },
              ],
            }),
            200,
          );
        }
        return http.Response('{"success": true}', 200);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: PrintersScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Edit Printer Group'), findsOneWidget);
      await tester.tap(find.text('Edit Printer Group'));
      await tester.pumpAndSettle();

      // All 3 groups rendered with checkboxes; Hot Kitchen initially checked
      expect(find.byType(Checkbox), findsNWidgets(3));
      expect(find.text('Hot Kitchen'), findsWidgets);
      expect(find.text('Bar Station'), findsOneWidget);
      expect(find.text('Dessert Counter'), findsOneWidget);

      // Select Bar Station & Dessert Counter cleanly alongside Hot Kitchen
      await tester.tap(find.text('Bar Station'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dessert Counter'));
      await tester.pumpAndSettle();

      expect(find.text('3 Printer Groups selected'), findsOneWidget);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await tester.pumpAndSettle();

      // Verify all 3 groups appear on printer row and persist cleanly
      expect(find.textContaining('GROUP: HOT KITCHEN'), findsOneWidget);
      expect(find.textContaining('GROUP: BAR STATION'), findsOneWidget);
      expect(find.textContaining('GROUP: DESSERT COUNTER'), findsOneWidget);

      final savedPrinters = await PrinterService.instance.list();
      expect(savedPrinters.single.effectivePrinterGroupIds, [1, 2, 3]);

      // Reopen Edit Printer Group and verify all 3 checkboxes stay checked
      await tester.tap(find.text('Edit Printer Group'));
      await tester.pumpAndSettle();
      final checkboxes = tester.widgetList<Checkbox>(find.byType(Checkbox)).toList();
      expect(checkboxes.length, 3);
      expect(checkboxes.every((c) => c.value == true), isTrue);
    });
  });
}
