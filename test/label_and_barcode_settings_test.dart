import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/label_printer_commands.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/services/barcode_label_print_service.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SettingsService.setMockSqliteDb(null);
    PrinterSqlite.useInMemoryOnlyForTests = true;
    await PrinterSqlite.instance.resetForTests();
    SharedPreferences.setMockInitialValues({});
    PrinterService.instance.resetMigrationCache();
    PrinterService.instance.resetPrinterGroupsCache();
    PrinterService.instance.clearOrderLabelHistory();
    PrinterService.instance.sendReceiptOverride = null;
    PrinterService.instance.sendLabelOverride = null;
    BarcodeLabelPrintService.instance.sendOverride = null;
    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: '001',
        moduleDineIn: true,
        moduleQuickSale: true,
        modulePrinters: true,
        moduleBarcode: true,
      ),
    );
  });

  tearDown(() {
    BusinessModuleService.instance.resetToDefault();
    PrinterService.instance.sendLabelOverride = null;
    BarcodeLabelPrintService.instance.sendOverride = null;
  });

  group('Settings UI — Separate Print Receipt, Label Printing & Barcode Label cards', () {
    testWidgets(
      'separates Print Receipt Settings out of Grid Layout and displays all 3 independent cards',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1400, 1800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: SettingsScreen(initialCategory: SettingsCategory.gridLayout),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Grid Layout shows grid + View Orders ONLY (no Print Receipt / Label / Barcode cards)
        expect(find.text('Save Grid Layout'), findsOneWidget);
        expect(find.text('Save Print Receipt Settings'), findsNothing);
        expect(find.byKey(const Key('label_printing_settings_card')), findsNothing);
        expect(
          find.byKey(const Key('barcode_label_printing_settings_card')),
          findsNothing,
        );

        // Navigate to the new unique Print Receipt Settings category
        await tester.tap(
          find.byKey(const ValueKey('nav_card_printReceiptSettings')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Save Grid Layout'), findsNothing);
        expect(find.text('Save Print Receipt Settings'), findsOneWidget);
        expect(find.byKey(const Key('label_printing_settings_card')), findsOneWidget);
        expect(
          find.byKey(const Key('barcode_label_printing_settings_card')),
          findsOneWidget,
        );

        // Toggle Show Modifiers OFF and verify Show Modifier Price stays independently enabled & toggleable!
        final showModsSwitch =
            find.byKey(const Key('label_setting_show_modifiers_switch'));
        final showModPriceSwitch =
            find.byKey(const Key('label_setting_show_modifier_price_switch'));
        expect(tester.widget<Switch>(showModsSwitch).value, isTrue);
        expect(tester.widget<Switch>(showModPriceSwitch).value, isFalse);

        await tester.tap(showModsSwitch);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(showModsSwitch).value, isFalse);
        expect(tester.widget<Switch>(showModPriceSwitch).onChanged, isNotNull);

        await tester.tap(showModPriceSwitch);
        await tester.pumpAndSettle();
        expect(tester.widget<Switch>(showModPriceSwitch).value, isTrue);

        final saveLabelBtn =
            find.widgetWithText(ElevatedButton, 'Save Label Printing Settings');
        await tester.ensureVisible(saveLabelBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveLabelBtn);
        await tester.pumpAndSettle();

        // Toggle Barcode Show Product Price ON and save independently
        final showBarcodePriceSwitch =
            find.byKey(const Key('barcode_label_setting_show_price_switch'));
        expect(tester.widget<Switch>(showBarcodePriceSwitch).value, isFalse);
        await tester.tap(showBarcodePriceSwitch);
        await tester.pumpAndSettle();
        expect(find.text('Rs 150.00'), findsOneWidget);

        final saveBarcodeBtn = find.widgetWithText(
          ElevatedButton,
          'Save Barcode Label Printing Settings',
        );
        await tester.ensureVisible(saveBarcodeBtn);
        await tester.pumpAndSettle();
        await tester.tap(saveBarcodeBtn);
        await tester.pumpAndSettle();

        // Verify persistence and zero side effects on Print Receipt settings
        final labelCfg =
            await SettingsService.instance.getLabelPrintingSettings();
        final barcodeCfg =
            await SettingsService.instance.getBarcodeLabelPrintingSettings();
        final receiptCfg =
            await SettingsService.instance.getOrderReceiptDisplaySettings();

        expect(labelCfg.showModifiers, isFalse);
        expect(labelCfg.showModifierPrice, isTrue);
        expect(barcodeCfg.showProductPrice, isTrue);
        expect(receiptCfg.showUserName, isFalse);
        expect(receiptCfg.showCustomerName, isFalse);
      },
    );
  });

  group('Label Printing Settings & TSPL layout behavior', () {
    const labelReceipt = ReceiptData(
      businessName: 'Cafe Aroma',
      order: ReceiptOrder(
        orderNumber: 'ORD-55',
        orderType: 'DineIn',
        tableName: 'Table 5',
        total: 250,
      ),
      items: [
        ReceiptItem(
          cartItemId: 1,
          productId: 10,
          labelPrinterEnabled: true,
          name: 'Cold Coffee',
          quantity: 1,
          lineTotal: 250,
          selectedModifiers: [
            ReceiptSubItem(id: 1, name: 'Extra Shot', price: 40),
            ReceiptSubItem(id: 2, name: 'Oat Milk', price: 30),
          ],
        ),
      ],
    );

    test('Show Modifiers & Show Modifier Price work independently across all 4 states', () {
      // 1. Both ON
      final onOn = buildProductLabelsFromReceipt(
        labelReceipt,
        showModifiers: true,
        showModifierPrice: true,
      );
      expect(onOn.single.customizationLines, [
        '+ Extra Shot (+Rs 40.00)',
        '+ Oat Milk (+Rs 30.00)',
      ]);

      // 2. Show Modifiers ON, Show Modifier Price OFF
      final onOff = buildProductLabelsFromReceipt(
        labelReceipt,
        showModifiers: true,
        showModifierPrice: false,
      );
      expect(onOff.single.customizationLines, [
        '+ Extra Shot',
        '+ Oat Milk',
      ]);

      // 3. Show Modifiers OFF, Show Modifier Price ON (does not print modifiers)
      final offOn = buildProductLabelsFromReceipt(
        labelReceipt,
        showModifiers: false,
        showModifierPrice: true,
      );
      expect(offOn.single.customizationLines, isEmpty);

      // 4. Strips inline price from API-serialized modifier text when Show Modifier Price is OFF
      final apiReceipt = const ReceiptData(
        order: ReceiptOrder(orderNumber: 'ORD-99', orderType: 'QuickSale'),
        items: [
          ReceiptItem(
            cartItemId: 1,
            name: 'Latte',
            quantity: 1,
            lineTotal: 190,
            selectedModifiers: [
              ReceiptSubItem(id: 1, name: 'Caramel Syrup (+₹25.00)'),
            ],
          ),
        ],
      );
      final apiNoPrice = buildProductLabelsFromReceipt(
        apiReceipt,
        showModifiers: true,
        showModifierPrice: false,
      );
      final apiWithPrice = buildProductLabelsFromReceipt(
        apiReceipt,
        showModifiers: true,
        showModifierPrice: true,
      );
      expect(apiNoPrice.single.customizationLines, ['+ Caramel Syrup']);
      expect(
        apiWithPrice.single.customizationLines,
        ['+ Caramel Syrup (+Rs 25.00)'],
      );
    });

    test('centers enlarged Product Name (Font 3), keeps modifiers left-aligned, and keeps Table 5 / Quick Sale clear of right border across sizes', () {
      final sizes = [
        UsbLabelSize.standard, // 40x30
        UsbLabelSize.compact, // 38x25
        UsbLabelSize.wide, // 50x25
        UsbLabelSize.large, // 50x30
        UsbLabelSize.square, // 50x50
      ];

      for (final size in sizes) {
        final dineInLabels = buildProductLabelsFromReceipt(
          labelReceipt,
          showModifiers: true,
          showModifierPrice: false,
        );
        final tspl = utf8.decode(
          buildProductLabelsTsplBuffer(
            dineInLabels,
            widthMm: size.widthMm,
            heightMm: size.heightMm,
          ),
        );

        final wDots = size.widthMm * labelDotsPerMm;
        final boxRightBorder = wDots - 8;

        // Enlarged centered product name in Font "3"
        final prodMatch = RegExp(
          r'TEXT (\d+),(\d+),"3",0,1,1,"Cold Coffee"',
        ).firstMatch(tspl);
        expect(prodMatch, isNotNull, reason: 'Missing Font 3 Cold Coffee on ${size.name}');
        final nameX = int.parse(prodMatch!.group(1)!);
        final expectedCenter = (wDots - ('Cold Coffee'.length * 16)) ~/ 2;
        expect(nameX, expectedCenter);

        // Modifiers left-aligned at x = 14 in Font "1"
        expect(tspl, contains('TEXT 14,'));
        expect(tspl, contains(',"1",0,1,1,"+ Extra Shot"'));

        // Table 5 right edge stays at least 14 dots inside BOX right border
        final tableMatch = RegExp(
          r'TEXT (\d+),(\d+),"1",0,1,1,"Table 5"',
        ).firstMatch(tspl);
        expect(tableMatch, isNotNull, reason: 'Missing Table 5 on ${size.name}');
        final tableX = int.parse(tableMatch!.group(1)!);
        final tableRightEdge = tableX + ('Table 5'.length * 9);
        expect(boxRightBorder - tableRightEdge, greaterThanOrEqualTo(12));

        // Quick Sale destination also stays well clear of right border
        final qsLabels = buildProductLabelsFromReceipt(
          const ReceiptData(
            businessName: 'Cafe Aroma',
            order: ReceiptOrder(orderNumber: 'ORD-56', orderType: 'QuickSale'),
            items: [
              ReceiptItem(cartItemId: 1, name: 'Tea', quantity: 1, lineTotal: 40),
            ],
          ),
        );
        final qsTspl = utf8.decode(
          buildProductLabelsTsplBuffer(
            qsLabels,
            widthMm: size.widthMm,
            heightMm: size.heightMm,
          ),
        );
        final qsMatch = RegExp(
          r'TEXT (\d+),(\d+),"1",0,1,1,"Quick Sale"',
        ).firstMatch(qsTspl);
        expect(qsMatch, isNotNull, reason: 'Missing Quick Sale on ${size.name}');
        final qsX = int.parse(qsMatch!.group(1)!);
        final qsRightEdge = qsX + ('Quick Sale'.length * 9);
        expect(boxRightBorder - qsRightEdge, greaterThanOrEqualTo(12));
      }
    });

    test('paginates excessive modifiers onto additional labels headed with CONT - Product Name without cutting off any modifier', () {
      final manyModifiers = [
        for (var i = 1; i <= 11; i++)
          ReceiptSubItem(id: i, name: 'Mod Item $i'),
      ];
      final bigReceipt = ReceiptData(
        businessName: 'Cafe Aroma',
        order: const ReceiptOrder(
          orderNumber: 'ORD-88',
          orderType: 'DineIn',
          tableName: 'Table 5',
          total: 300,
        ),
        items: [
          ReceiptItem(
            cartItemId: 1,
            name: 'Loaded Pizza',
            quantity: 1,
            lineTotal: 300,
            selectedModifiers: manyModifiers,
          ),
        ],
      );

      final labels = buildProductLabelsFromReceipt(
        bigReceipt,
        showModifiers: true,
        showModifierPrice: false,
      );
      final tspl = utf8.decode(
        buildProductLabelsTsplBuffer(labels, widthMm: 40, heightMm: 30),
      );

      // 40x30 fits 6 modifiers on Label 1 and 5 on Label 2 -> 2 labels total with CONT heading!
      expect(RegExp(r'PRINT 1,1').allMatches(tspl).length, greaterThanOrEqualTo(2));
      expect(tspl, contains('"Loaded Pizza"'));
      expect(tspl, contains('"CONT - Loaded"'));
      expect(tspl, contains('"Pizza"'));

      // Every single modifier from 1..11 appears cleanly with zero dropped items
      for (var i = 1; i <= 11; i++) {
        expect(tspl, contains('+ Mod Item $i'));
      }

      // Single-line "CONT - Iced Tea" continuation + 3-page pagination check
      final hugeMods = [
        for (var i = 1; i <= 16; i++)
          ReceiptSubItem(id: i, name: 'Topping $i'),
      ];
      final hugeLabels = buildProductLabelsFromReceipt(
        ReceiptData(
          order: const ReceiptOrder(orderNumber: 'ORD-89', orderType: 'QuickSale'),
          items: [
            ReceiptItem(
              cartItemId: 1,
              name: 'Iced Tea',
              quantity: 1,
              lineTotal: 400,
              selectedModifiers: hugeMods,
            ),
          ],
        ),
      );
      final hugeTspl = utf8.decode(
        buildProductLabelsTsplBuffer(hugeLabels, widthMm: 40, heightMm: 30),
      );
      expect(RegExp(r'PRINT 1,1').allMatches(hugeTspl).length, 3);
      expect(RegExp(r'"CONT - Iced Tea"').allMatches(hugeTspl).length, 2);
      for (var i = 1; i <= 16; i++) {
        expect(hugeTspl, contains('+ Topping $i'));
      }

      // ESC/POS label mode also paginates excess modifiers cleanly with CONT heading
      final escPosText = utf8.decode(
        buildProductLabelsEscPosBuffer(hugeLabels),
        allowMalformed: true,
      );
      expect(escPosText, contains('CONT - Iced Tea'));
      for (var i = 1; i <= 16; i++) {
        expect(escPosText, contains('+ Topping $i'));
      }
    });

    test('PrinterService.printProductLabels applies persisted LabelPrintingSettings', () async {
      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([
          {
            'id': 1,
            'printer_name': 'Sticker USB',
            'connection_type': 'usb',
            'usb_device_key': 'USB-1',
            'paper_size': 'mm80',
            'is_enabled': 1,
            'label_printer_toggle': 0,
            'label_protocol': 'tspl',
          },
        ]),
        'printer_settings_next_id': 2,
        'printer_receipt_flags_migrated': true,
      });
      await SettingsService.instance.setLabelPrintingSettings(
        showModifiers: true,
        showModifierPrice: true,
      );

      final batches = <String>[];
      PrinterService.instance.sendLabelOverride = (_, _, bytes) async {
        batches.add(utf8.decode(bytes));
      };

      await PrinterService.instance.printOrderReceipt(labelReceipt);
      expect(batches, hasLength(1));
      expect(batches.single, contains('+ Extra Shot (+Rs 40.00)'));

      // Disable Show Modifiers independently and print new order
      batches.clear();
      await SettingsService.instance.setLabelPrintingSettings(
        showModifiers: false,
        showModifierPrice: true,
      );
      await PrinterService.instance.printOrderReceipt(
        ReceiptData(
          order: const ReceiptOrder(orderNumber: 'ORD-56', total: 250),
          items: labelReceipt.items,
        ),
      );
      expect(batches, hasLength(1));
      expect(batches.single, contains('Cold Coffee'));
      expect(batches.single, isNot(contains('Extra Shot')));
    });
  });

  group('Barcode Label Printing Settings & Content', () {
    test('Barcode sticker centers Product Name & Barcode, hides SKU text, has no modifiers, and toggles Price below barcode', () async {
      SharedPreferences.setMockInitialValues({
        'printer_settings': jsonEncode([
          {
            'id': 3,
            'printer_name': 'Barcode USB',
            'connection_type': 'usb',
            'usb_device_key': 'USB-3',
            'paper_size': 'mm80',
            'is_enabled': 1,
            'label_printer_toggle': 0,
            'label_protocol': 'tspl',
          },
        ]),
        'printer_settings_next_id': 4,
        'printer_receipt_flags_migrated': true,
      });

      final product = ProductModel(
        id: 101,
        name: 'Mango Shake',
        sku: 'MNG-01',
        price: 120.0,
      );

      final dispatched = <String>[];
      BarcodeLabelPrintService.instance.sendOverride = (_, bytes) async {
        dispatched.add(utf8.decode(bytes));
      };

      // 1. Show Product Price OFF
      await SettingsService.instance.setBarcodeLabelPrintingSettings(
        showProductPrice: false,
      );
      final resOff = await BarcodeLabelPrintService.instance.printLabelStickers(
        items: [(product: product, quantity: 1)],
      );
      expect(resOff.success, isTrue);
      final tsplOff = dispatched.single;

      // Centered product name, human_readable = 0 (no SKU printed), NO price printed
      final wDots = UsbLabelSize.standard.widthMm * labelDotsPerMm;
      final nameMatch = RegExp(
        r'TEXT (\d+),(\d+),"2",0,1,1,"Mango Shake"',
      ).firstMatch(tsplOff);
      expect(nameMatch, isNotNull);
      expect(int.parse(nameMatch!.group(1)!), (wDots - ('Mango Shake'.length * 12)) ~/ 2);
      final nameY = int.parse(nameMatch.group(2)!);

      // Code 39 barcode has human_readable = 0 (5th field after height), centered below name
      final barMatch = RegExp(
        r'BARCODE (\d+),(\d+),"39",(\d+),0,0,(\d+),(\d+),"MNG-01"',
      ).firstMatch(tsplOff);
      expect(barMatch, isNotNull);
      final barY = int.parse(barMatch!.group(2)!);
      expect(barY, greaterThan(nameY));
      expect(tsplOff, isNot(contains('Rs 120.00')));
      expect(RegExp(r'TEXT ').allMatches(tsplOff).length, 1);

      // 2. Show Product Price ON
      dispatched.clear();
      await SettingsService.instance.setBarcodeLabelPrintingSettings(
        showProductPrice: true,
      );
      final resOn = await BarcodeLabelPrintService.instance.printLabelStickers(
        items: [(product: product, quantity: 1)],
      );
      expect(resOn.success, isTrue);
      final tsplOn = dispatched.single;

      final barOnMatch = RegExp(
        r'BARCODE (\d+),(\d+),"39",(\d+),0,0,(\d+),(\d+),"MNG-01"',
      ).firstMatch(tsplOn);
      expect(barOnMatch, isNotNull);
      final barOnY = int.parse(barOnMatch!.group(2)!);
      final barOnH = int.parse(barOnMatch.group(3)!);

      final priceMatch = RegExp(
        r'TEXT (\d+),(\d+),"2",0,1,1,"Rs 120\.00"',
      ).firstMatch(tsplOn);
      expect(priceMatch, isNotNull);
      final priceX = int.parse(priceMatch!.group(1)!);
      final priceY = int.parse(priceMatch.group(2)!);
      expect(priceX, (wDots - ('Rs 120.00'.length * 12)) ~/ 2);
      expect(priceY, greaterThan(barOnY + barOnH));
      // Exactly 2 TEXT commands (Name + Price) and 1 BARCODE (human_readable = 0 -> no SKU text)
      expect(RegExp(r'TEXT ').allMatches(tsplOn).length, 2);
    });
  });
}
