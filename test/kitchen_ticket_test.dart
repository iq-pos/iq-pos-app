import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';

/// The printable text of a built buffer, with the ESC/POS control bytes
/// stripped, so assertions read like the paper rather than like a hex dump.
String printedText(List<int> buffer) {
  final out = <int>[];
  for (var i = 0; i < buffer.length; i++) {
    final byte = buffer[i];

    // ESC x y — two-byte commands, except ESC @ (init) which takes none.
    if (byte == 0x1b) {
      i += (i + 1 < buffer.length && buffer[i + 1] == 0x40) ? 1 : 2;
      continue;
    }
    // GS x y z — the commands this builder emits are 3 or 4 bytes wide.
    if (byte == 0x1d) {
      if (i + 1 < buffer.length && buffer[i + 1] == 0x21) {
        i += 2; // GS ! n
      } else {
        i += 3; // GS L / GS V
      }
      continue;
    }
    out.add(byte);
  }
  return utf8.decode(out, allowMalformed: true);
}

ReceiptData _data({
  required ReceiptOrder order,
  required List<ReceiptItem> items,
}) =>
    ReceiptData(
      businessName: 'Spice Garden',
      order: order,
      items: items,
      paperSize: PaperSize.mm80,
      document: PrintDocument.kitchenTicket,
    );

void main() {
  group('kitchen ticket', () {
    final createdAt = DateTime(2026, 3, 9, 19, 42, 5);

    test('carries no money anywhere on the paper', () async {
      final buffer = await buildKitchenTicketBuffer(_data(
        order: ReceiptOrder(
          orderNumber: 'ORD-482910',
          orderType: 'QuickSale',
          customerName: 'Ravi',
          subtotal: 450,
          discount: 50,
          taxAmount: 20,
          taxPercentage: 5,
          total: 420,
          createdAt: createdAt,
        ),
        items: const [
          ReceiptItem(
            cartItemId: 0,
            name: 'Chicken Biryani',
            quantity: 2,
            lineTotal: 450,
          ),
        ],
      ));

      final text = printedText(buffer);

      // The whole point of the format: a cook must never be handed a price, and
      // this paper must never be mistakable for the customer's receipt.
      expect(text, isNot(contains('Rs')));
      expect(text, isNot(contains('450')));
      expect(text, isNot(contains('420')));
      expect(text, isNot(contains('Total')));
      expect(text, isNot(contains('Subtotal')));
      expect(text, isNot(contains('Tax')));
      expect(text, isNot(contains('Thank You')));
    });

    test('prints the order number, the dish and the count', () async {
      final buffer = await buildKitchenTicketBuffer(_data(
        order: ReceiptOrder(
          orderNumber: 'ORD-482910',
          orderType: 'QuickSale',
          customerName: 'Ravi',
          createdAt: createdAt,
        ),
        items: const [
          ReceiptItem(
            cartItemId: 0,
            name: 'Chicken Biryani',
            quantity: 2,
            lineTotal: 450,
          ),
        ],
      ));

      final text = printedText(buffer);

      expect(text, contains('KITCHEN'));
      expect(text, contains('ORD-482910'));
      expect(text, contains('2 x Chicken Biryani'));
      expect(text, contains('09/03/2026'));
      expect(text, contains('19:42:05'));
    });

    test('addresses a dine-in ticket to its table', () async {
      final buffer = await buildKitchenTicketBuffer(_data(
        order: ReceiptOrder(
          orderNumber: 'ORD-1',
          orderType: 'DineIn',
          tableName: 'Table 6',
          terminalName: 'Waiter Tablet A',
          createdAt: createdAt,
        ),
        items: const [
          ReceiptItem(
              cartItemId: 0, name: 'Paneer Tikka', quantity: 1, lineTotal: 220),
        ],
      ));

      final text = printedText(buffer);
      expect(text, contains('Table 6'));
      expect(text, contains('Waiter Tablet A'));
    });

    test('names the walk-in when a quick sale has no customer', () async {
      final buffer = await buildKitchenTicketBuffer(_data(
        order: ReceiptOrder(
          orderNumber: 'ORD-2',
          orderType: 'QuickSale',
          createdAt: createdAt,
        ),
        items: const [
          ReceiptItem(cartItemId: 0, name: 'Tea', quantity: 1, lineTotal: 20),
        ],
      ));

      expect(printedText(buffer), contains('Quick Sale'));
    });

    test('lists combo contents and modifiers under their dish', () async {
      final buffer = await buildKitchenTicketBuffer(_data(
        order: ReceiptOrder(
          orderNumber: 'ORD-3',
          orderType: 'DineIn',
          tableName: 'Table 2',
          createdAt: createdAt,
        ),
        items: const [
          ReceiptItem(
            cartItemId: 0,
            name: 'Family Combo',
            quantity: 1,
            lineTotal: 900,
            comboItems: [
              ReceiptSubItem(id: 0, name: 'Butter Naan'),
              ReceiptSubItem(id: 1, name: 'Dal Fry'),
            ],
            selectedModifiers: [
              ReceiptSubItem(id: 0, name: 'Extra cheese (x2)'),
            ],
          ),
        ],
      ));

      final text = printedText(buffer);
      // The kitchen cooks the components, so they have to survive onto paper.
      expect(text, contains('Butter Naan'));
      expect(text, contains('Dal Fry'));
      expect(text, contains('Extra cheese (x2)'));
    });

    test('the document flag is what routes a build, not the call site',
        () async {
      const order = ReceiptOrder(
        orderNumber: 'ORD-4',
        orderType: 'QuickSale',
        total: 100,
      );
      const items = [
        ReceiptItem(cartItemId: 0, name: 'Coffee', quantity: 1, lineTotal: 100),
      ];

      // Every printer path goes through buildReceiptBuffer, so the flag alone
      // has to be enough to change what comes out.
      final asTicket = await buildReceiptBuffer(ReceiptData(
        order: order,
        items: items,
        document: PrintDocument.kitchenTicket,
      ));
      final asReceipt = await buildReceiptBuffer(const ReceiptData(
        order: order,
        items: items,
      ));

      expect(printedText(asTicket), contains('KITCHEN'));
      expect(printedText(asReceipt), contains('Order Receipt'));
      expect(printedText(asReceipt), contains('Rs 100.00'));
    });
  });
}
