import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';

String _printedText(List<int> buffer) {
  final out = <int>[];
  for (var i = 0; i < buffer.length; i++) {
    final byte = buffer[i];
    if (byte == 0x1b) {
      i += (i + 1 < buffer.length && buffer[i + 1] == 0x40) ? 1 : 2;
      continue;
    }
    if (byte == 0x1d) {
      if (i + 1 < buffer.length && buffer[i + 1] == 0x21) {
        i += 2;
      } else {
        i += 3;
      }
      continue;
    }
    out.add(byte);
  }
  return utf8.decode(out, allowMalformed: true);
}

void main() {
  group('Receipt modifier formatting', () {
    final createdAt = DateTime(2026, 12, 15, 13, 30, 0);

    ReceiptOrder baseOrder({String type = 'DineIn'}) => ReceiptOrder(
          orderNumber: 'ORD-9001',
          status: 'Completed',
          orderType: type,
          tableName: type == 'DineIn' ? 'Table 4' : null,
          pax: type == 'DineIn' ? 2 : null,
          subtotal: 340.0,
          discount: 0.0,
          taxAmount: 17.0,
          taxPercentage: 5.0,
          total: 357.0,
          createdAt: createdAt,
        );

    List<ReceiptItem> apiItems() => [
          ReceiptItem.fromOrderItem({
            'id': 1,
            'product_id': 10,
            'product_name':
                'Classic Burger\n• Extra Cheese (x2) (+₹80.00)\n• Sauce (Spicy) (+₹15.00)\n• Less Onion',
            'quantity': 1,
            'price': 195.0,
            'line_total': 195.0,
          }, 0),
          ReceiptItem.fromOrderItem({
            'id': 2,
            'product_id': 12,
            'product_name': 'Burger Combo',
            'quantity': 1,
            'price': 145.0,
            'line_total': 145.0,
            'combo_items': [
              {
                'included_product_id': 10,
                'included_product_name': 'Mini Burger',
              },
              {
                'included_product_id': 11,
                'included_product_name': 'Fries',
              },
            ],
            'modifiers': [
              {
                'included_product_id': 10,
                'modifier_name': 'Extra Patty',
                'unit_price': 35.0,
                'quantity': 1,
              },
              {
                'included_product_id': 11,
                'modifier_name': 'Peri Peri',
                'unit_price': 15.0,
                'quantity': 2,
              },
            ],
          }, 1),
        ];

    test('Kitchen receipt omits all modifier prices and shows only names',
        () async {
      final buffer = await buildReceiptBuffer(
        ReceiptData(
          businessName: 'Test Kitchen',
          order: baseOrder(),
          items: apiItems(),
          paperSize: PaperSize.mm80,
          document: PrintDocument.kitchenTicket,
        ),
      );

      final text = _printedText(buffer);

      expect(text, contains('1 x Classic Burger'));
      expect(text, contains('    * Extra Cheese (x2)'));
      expect(text, contains('    * Sauce (Spicy)'));
      expect(text, contains('    * Less Onion'));
      expect(text, contains('1 x Burger Combo'));
      expect(text, contains('    > Mini Burger'));
      expect(text, contains('      * Extra Patty'));
      expect(text, contains('    > Fries'));
      expect(text, contains('      * Peri Peri (x2)'));

      expect(text, isNot(contains('₹')));
      expect(text, isNot(contains('Rs')));
      expect(text, isNot(contains('80.00')));
      expect(text, isNot(contains('15.00')));
      expect(text, isNot(contains('35.00')));
      expect(text, isNot(contains('30.00')));
      expect(text, isNot(contains('(+')));
    });

    test('Kitchen amendment & void tickets omit modifier prices across VOID and NEW PRODUCTS',
        () async {
      final multilineFallbackItem = ReceiptItem(
        cartItemId: 0,
        name: 'Pasta\n• Extra Olives (+₹45.00)',
        quantity: 1,
        lineTotal: 245.0,
      );

      final amendmentBuffer = await buildKitchenTicketBuffer(
        ReceiptData(
          businessName: 'Test Kitchen',
          order: baseOrder(),
          items: apiItems(),
          voidedItems: [multilineFallbackItem],
          kitchenAmendment: true,
          paperSize: PaperSize.mm80,
          document: PrintDocument.kitchenTicket,
        ),
      );
      final amendmentText = _printedText(amendmentBuffer);
      expect(amendmentText, contains('VOID'));
      expect(amendmentText, contains('1 x Pasta'));
      expect(amendmentText, contains('    * Extra Olives'));
      expect(amendmentText, contains('NEW PRODUCTS'));
      expect(amendmentText, contains('    * Extra Cheese (x2)'));
      expect(amendmentText, isNot(contains('₹')));
      expect(amendmentText, isNot(contains('Rs')));
      expect(amendmentText, isNot(contains('45.00')));
      expect(amendmentText, isNot(contains('80.00')));

      final voidBuffer = await buildVoidTicketBuffer(
        ReceiptData(
          businessName: 'Test Kitchen',
          order: baseOrder(),
          items: apiItems(),
          voidedItems: apiItems(),
          paperSize: PaperSize.mm80,
          document: PrintDocument.voidTicket,
        ),
      );
      final voidText = _printedText(voidBuffer);
      expect(voidText, contains('    * Extra Cheese (x2)'));
      expect(voidText, contains('      * Extra Patty'));
      expect(voidText, isNot(contains('₹')));
      expect(voidText, isNot(contains('Rs')));
      expect(voidText, isNot(contains('80.00')));
      expect(voidText, isNot(contains('35.00')));
    });

    test('Order receipt replaces ₹ with Rs on modifier amounts (80mm & 58mm)',
        () async {
      for (final size in [PaperSize.mm80, PaperSize.mm58]) {
        final buffer = await buildReceiptBuffer(
          ReceiptData(
            businessName: 'Test Cafe',
            order: baseOrder(type: 'QuickSale'),
            items: apiItems(),
            paperSize: size,
            document: PrintDocument.receipt,
          ),
        );

        final text = _printedText(buffer);

        expect(text, isNot(contains('₹')));
        expect(text, contains('  > Extra Cheese (x2) (+Rs 80.00)'));
        expect(text, contains('  > Sauce (Spicy) (+Rs 15.00)'));
        expect(text, contains('  > Less Onion'));
        expect(text, isNot(contains('Less Onion (+Rs')));
        expect(text, contains('  > Mini Burger'));
        expect(text, contains('    * Extra Patty (+Rs 35.00)'));
        expect(text, contains('  > Fries'));
        expect(text, contains('    * Peri Peri (x2) (+Rs 30.00)'));
      }
    });

    test('Order receipt formats checkout ReceiptSubItem.price with Rs and omits zero price',
        () async {
      final checkoutItems = const [
        ReceiptItem(
          cartItemId: 0,
          name: 'Cold Coffee',
          quantity: 1,
          lineTotal: 160.0,
          selectedModifiers: [
            ReceiptSubItem(id: 0, name: 'Extra Shot', price: 40.0),
            ReceiptSubItem(id: 1, name: 'Less Ice', price: 0.0),
          ],
          comboItems: [
            ReceiptSubItem(
              id: 0,
              name: 'Brownie',
              modifiers: [
                ReceiptSubItem(id: 0, name: 'Hot Fudge x2', price: 50.0, quantity: 2),
              ],
            ),
          ],
        ),
      ];

      final orderText = _printedText(
        await buildReceiptBuffer(
          ReceiptData(
            businessName: 'Test Cafe',
            order: baseOrder(type: 'QuickSale'),
            items: checkoutItems,
            document: PrintDocument.receipt,
          ),
        ),
      );
      expect(orderText, isNot(contains('₹')));
      expect(orderText, contains('  > Extra Shot (+Rs 40.00)'));
      expect(orderText, contains('  > Less Ice'));
      expect(orderText, isNot(contains('Less Ice (+Rs')));
      expect(orderText, contains('    * Hot Fudge x2 (+Rs 50.00)'));

      final kitchenText = _printedText(
        await buildKitchenTicketBuffer(
          ReceiptData(
            businessName: 'Test Cafe',
            order: baseOrder(type: 'QuickSale'),
            items: checkoutItems,
            document: PrintDocument.kitchenTicket,
          ),
        ),
      );
      expect(kitchenText, contains('    * Extra Shot'));
      expect(kitchenText, contains('    * Less Ice'));
      expect(kitchenText, contains('      * Hot Fudge x2'));
      expect(kitchenText, isNot(contains('Rs')));
      expect(kitchenText, isNot(contains('40.00')));
      expect(kitchenText, isNot(contains('50.00')));
    });
  });
}
