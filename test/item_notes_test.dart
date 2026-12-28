import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/utils/cart_signature.dart';
import 'package:flutter_frontend/utils/kitchen_delta.dart';
import 'package:flutter_frontend/widgets/cart_item_note_dialog.dart';
import 'package:flutter_frontend/widgets/cart_quantity_dialog.dart';

void main() {
  group('Item notes signatures and kitchen keys', () {
    final juice = ProductModel(
      id: 10,
      name: 'Orange Juice',
      price: 20.0,
      categoryName: 'Juice',
    );

    test('cartSignature keeps legacy format when note is empty', () {
      expect(
        cartSignature(juice, const [], 20.0),
        equals('10||20.00'),
      );
      expect(
        cartSignature(juice, const [], 20.0, notes: '   '),
        equals('10||20.00'),
      );
    });

    test('cartSignature separates items with different notes', () {
      final plain = cartSignature(juice, const [], 20.0);
      final lessSugar = cartSignature(juice, const [], 20.0, notes: 'Less Sugar');
      final noIce = cartSignature(juice, const [], 20.0, notes: 'No Ice');

      expect(lessSugar, isNot(equals(plain)));
      expect(noIce, isNot(equals(lessSugar)));
    });

    test('kitchenItemKey matches legacy format without note and appends note suffix when present', () {
      expect(
        kitchenItemKey(10, 'Orange Juice', 20.0),
        equals('10|Orange Juice|20.00'),
      );
      expect(
        kitchenItemKey(10, 'Orange Juice', 20.0, notes: 'Less Sugar, No Ice'),
        equals('10|Orange Juice|20.00|note:Less Sugar, No Ice'),
      );
    });

    test('KitchenLine.fromJson preserves notes and differentiates keys', () {
      final line = KitchenLine.fromJson({
        'product_id': 10,
        'product_name': 'Orange Juice',
        'price': 20,
        'quantity': 2,
        'notes': '  No Ice  ',
      });
      expect(line.notes, equals('No Ice'));
      expect(line.itemKey, equals('10|Orange Juice|20.00|note:No Ice'));
      expect(line.copyWithQuantity(1).notes, equals('No Ice'));
    });

    test('ReceiptItem.fromOrderItem preserves trimmed notes', () {
      final item = ReceiptItem.fromOrderItem({
        'id': 1,
        'product_id': 10,
        'product_name': 'Orange Juice',
        'quantity': 1,
        'price': 20.0,
        'notes': '  Less Sugar  ',
      }, 0);
      expect(item.hasNotes, isTrue);
      expect(item.notes, equals('Less Sugar'));
    });
  });

  group('ESC/POS printing with item notes', () {
    final sampleOrder = ReceiptOrder(
      orderNumber: 'ORD-1001',
      orderType: 'QuickSale',
      subtotal: 20.0,
      taxAmount: 0.0,
      total: 20.0,
      createdAt: DateTime(2026, 12, 28, 13, 30),
    );
    final notedItem = ReceiptItem(
      cartItemId: 1,
      productId: 10,
      name: 'Orange Juice',
      quantity: 2,
      lineTotal: 40.0,
      notes: 'Less Sugar, No Ice',
    );

    test('Order receipt buffer includes note symbol and text', () async {
      final bytes = await buildReceiptBuffer(
        ReceiptData(
          businessName: 'IQ Cafe',
          order: sampleOrder,
          items: [notedItem],
          paperSize: PaperSize.mm80,
        ),
      );
      final text = utf8.decode(bytes, allowMalformed: true);
      expect(text, contains('[*] Note: Less Sugar, No Ice'));
    });

    test('Kitchen ticket buffer includes bold note marker and text', () async {
      final bytes = await buildKitchenTicketBuffer(
        ReceiptData(
          businessName: 'IQ Cafe',
          order: sampleOrder,
          items: [notedItem],
          document: PrintDocument.kitchenTicket,
          paperSize: PaperSize.mm80,
        ),
      );
      final text = utf8.decode(bytes, allowMalformed: true);
      expect(text, contains('[*] NOTE: Less Sugar, No Ice'));
    });

    test('Void ticket buffer includes note text', () async {
      final bytes = await buildVoidTicketBuffer(
        ReceiptData(
          businessName: 'IQ Cafe',
          order: sampleOrder,
          items: const [],
          voidedItems: [notedItem],
          document: PrintDocument.voidTicket,
          paperSize: PaperSize.mm80,
        ),
      );
      final text = utf8.decode(bytes, allowMalformed: true);
      expect(text, contains('[*] NOTE: Less Sugar, No Ice'));
    });
  });

  group('Item note dialogs and cart header UI', () {
    testWidgets('CartItemHeaderRow triggers name tap and shows note icon', (tester) async {
      var nameTapped = false;
      var iconTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 500,
              child: CartItemHeaderRow(
                productName: 'Orange Juice',
                itemNote: 'No Ice',
                onNameTap: () => nameTapped = true,
                onNoteTap: () => iconTapped = true,
                controls: const SizedBox(width: 120, height: 32),
              ),
            ),
          ),
        ),
      );

      expect(find.byKey(const ValueKey('cart_item_note_icon')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cart_item_note_icon')));
      expect(iconTapped, isTrue);

      await tester.tap(find.byKey(const ValueKey('cart_item_name_tap')));
      expect(nameTapped, isTrue);
    });

    testWidgets('showItemNoteDialog lets user tap preset chips and save with Done', (tester) async {
      String? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  saved = await showItemNoteDialog(
                    context,
                    productName: 'Orange Juice',
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Less Sugar'));
      await tester.tap(find.text('No Ice'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('item_note_done_button')));
      await tester.pumpAndSettle();

      expect(saved, equals('Less Sugar, No Ice'));
    });

    testWidgets('showItemNoteViewDialog shows saved note and Edit button returns true', (tester) async {
      bool? shouldEdit;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  shouldEdit = await showItemNoteViewDialog(
                    context,
                    productName: 'Orange Juice',
                    note: 'Less Sugar',
                  );
                },
                child: const Text('View'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('View'));
      await tester.pumpAndSettle();

      expect(find.text('Less Sugar'), findsOneWidget);
      await tester.tap(find.text('Edit Note'));
      await tester.pumpAndSettle();

      expect(shouldEdit, isTrue);
    });
  });
}
