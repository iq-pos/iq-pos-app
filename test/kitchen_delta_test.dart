import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/utils/kitchen_delta.dart';

/// The printable text of a built buffer, with the ESC/POS control bytes
/// stripped, so assertions read like the paper rather than like a hex dump.
/// Same helper as kitchen_ticket_test.dart, kept local so importing one test
/// file from another never becomes the pattern.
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

// ══════════════════════════════════════════════════════
//  INCREMENTAL KITCHEN IN
//
//  Every case here is a way the kitchen can end up cooking the wrong amount of
//  food, which is why they are worth pinning: a round that reprints becomes a
//  second meal nobody ordered, and one that fails to print becomes a table
//  waiting on something that was never started.
// ══════════════════════════════════════════════════════

/// A kitchen state as the orders API sends it back.
Map<String, dynamic> _order(List<Map<String, dynamic>> sent) => {
      'id': 1,
      'kitchen_sent_items': sent,
    };

Map<String, dynamic> _line(
  int? productId,
  String name,
  double price,
  int quantity,
) =>
    {
      'product_id': productId,
      'product_name': name,
      'price': price,
      'quantity': quantity,
    };

void main() {
  group('kitchen item identity', () {
    test('is the product, the printed name and the unit price', () {
      expect(
        kitchenItemKey(7, 'Burger', 120),
        '7|Burger|120.00',
      );
    });

    test('separates the same dish ordered with different extras', () {
      // These two lines are one product id and two different things to cook.
      // Merging them would send the kitchen one ticket for both.
      final plain = kitchenItemKey(7, 'Burger', 120);
      final withCheese = kitchenItemKey(7, 'Burger\n• Extra cheese', 140);

      expect(plain, isNot(withCheese));
    });

    test('separates the same dish at an overridden price', () {
      expect(
        kitchenItemKey(7, 'Burger', 120),
        isNot(kitchenItemKey(7, 'Burger', 100)),
      );
    });

    test('is stable across a round trip through the order', () {
      // The cart builds the key from a live line; the kitchen state rebuilds it
      // from what the database stored. A drift between the two would make every
      // line look brand new on the next press.
      final fromCart = kitchenItemKey(7, 'Burger\n• Extra cheese (x2)', 160);
      final fromOrder = kitchenSentFromOrder(_order([
        _line(7, 'Burger\n• Extra cheese (x2)', 160, 1),
      ]));

      expect(fromOrder.keys.single, fromCart);
    });

    test('a price with more than two decimals still lands on one key', () {
      // Money arrives as a double and leaves as DECIMAL(10,2). Rounding both
      // sides the same way is what stops 120.004 and 120 being two dishes.
      expect(kitchenItemKey(7, 'Burger', 120.004), '7|Burger|120.00');
    });
  });

  group('kitchen sent state', () {
    test('sums duplicate lines into one quantity', () {
      final sent = kitchenSentFromOrder(_order([
        _line(7, 'Burger', 120, 2),
        _line(7, 'Burger', 120, 3),
      ]));

      expect(sent, {'7|Burger|120.00': 5});
    });

    test('reads an order that has never been sent as knowing nothing', () {
      expect(kitchenSentFromOrder({'id': 1}), isEmpty);
      expect(kitchenSentFromOrder(_order([])), isEmpty);
    });
  });

  group('pending kitchen changes', () {
    const apple = 'Apple';
    const burger = 'Burger';
    const coffee = 'Coffee';

    test('a first order owes the kitchen everything', () {
      expect(hasPendingKitchenChanges({apple: 4}, {}), isTrue);
    });

    test('nothing is pending once the kitchen has the same order', () {
      expect(
        hasPendingKitchenChanges({apple: 4, burger: 2}, {apple: 4, burger: 2}),
        isFalse,
      );
    });

    test('a new product is pending', () {
      expect(
        hasPendingKitchenChanges({apple: 4, burger: 6}, {apple: 4}),
        isTrue,
      );
    });

    test('an increased quantity is pending', () {
      expect(hasPendingKitchenChanges({apple: 6}, {apple: 4}), isTrue);
    });

    test('a reduced quantity is pending', () {
      // The kitchen is cooking four and the table wants two. Two have to be
      // voided, so there is as much to say here as when a dish is added.
      expect(hasPendingKitchenChanges({apple: 2}, {apple: 4}), isTrue);
    });

    test('a deleted product is pending', () {
      expect(hasPendingKitchenChanges({}, {apple: 4}), isTrue);
    });

    test('additions and voids in the same press are one pending state', () {
      expect(
        hasPendingKitchenChanges(
          {apple: 3, coffee: 1, 'Pizza': 2},
          {apple: 4, burger: 2, coffee: 1},
        ),
        isTrue,
      );
    });

    test('a change made and undone leaves nothing pending', () {
      // The state is a comparison, not an "edited since" flag. A waiter who
      // adds a dish and takes it off again has told the kitchen nothing, and
      // pressing Kitchen In must not produce a blank ticket.
      final sent = {apple: 4};
      final afterAdd = {apple: 4, burger: 1};
      final afterUndo = {apple: 4};

      expect(hasPendingKitchenChanges(afterAdd, sent), isTrue);
      expect(hasPendingKitchenChanges(afterUndo, sent), isFalse);
    });

    test('a line that dropped to zero is not treated as still ordered', () {
      expect(hasPendingKitchenChanges({apple: 0}, {}), isFalse);
      expect(hasPendingKitchenChanges({apple: 0}, {apple: 4}), isTrue);
    });
  });

  group('kitchen delta payloads', () {
    test('reads new and void lines out of a claim response', () {
      final delta = KitchenDelta.fromResponse({
        'first_send': false,
        'new_items': [_line(9, 'Pizza', 300, 2)],
        'void_items': [_line(7, 'Burger', 120, 2)],
      });

      expect(delta.isNotEmpty, isTrue);
      expect(delta.isFirstSend, isFalse);
      expect(delta.newItems.single.productName, 'Pizza');
      expect(delta.newItems.single.quantity, 2);
      expect(delta.voidItems.single.productName, 'Burger');
      expect(delta.voidItems.single.quantity, 2);
    });

    test('an empty response is an empty delta, not a malformed one', () {
      final delta = KitchenDelta.fromResponse({
        'has_pending': false,
        'new_items': <dynamic>[],
        'void_items': <dynamic>[],
      });

      expect(delta.isEmpty, isTrue);
    });

    test('a response with no delta arrays at all still parses', () {
      expect(KitchenDelta.fromResponse({'success': true}).isEmpty, isTrue);
    });
  });

  group('amendment tickets', () {
    ReceiptItem item(String name, int qty) =>
        ReceiptItem(cartItemId: 0, name: name, quantity: qty, lineTotal: 0);

    ReceiptData ticket({
      List<ReceiptItem> newItems = const [],
      List<ReceiptItem> voided = const [],
      bool amendment = true,
    }) =>
        ReceiptData(
          businessName: 'Spice Garden',
          order: ReceiptOrder(
            orderNumber: 'ORD-1001',
            orderType: 'DineIn',
            tableName: 'Table 4',
            createdAt: DateTime(2026, 3, 9, 19, 42, 5),
          ),
          items: newItems,
          voidedItems: voided,
          kitchenAmendment: amendment,
          paperSize: PaperSize.mm80,
          document: PrintDocument.kitchenTicket,
        );

    test('both kinds of change share one ticket, voids first', () async {
      final text = printedText(await buildKitchenTicketBuffer(ticket(
        voided: [item('Apple', 2), item('Orange', 1)],
        newItems: [item('Banana', 1), item('Grapes', 1)],
      )));

      expect(text, contains('VOID'));
      expect(text, contains('NEW PRODUCTS'));
      // The cancelled dish may be the one on the stove, so the stop is read
      // before the start.
      expect(text.indexOf('VOID'), lessThan(text.indexOf('NEW PRODUCTS')));

      expect(text, contains('2 x Apple'));
      expect(text, contains('1 x Orange'));
      expect(text, contains('1 x Banana'));
      expect(text, contains('1 x Grapes'));

      // Each dish sits under the right heading, not merely somewhere on the
      // paper — the two sections mean opposite things.
      final newHeading = text.indexOf('NEW PRODUCTS');
      expect(text.indexOf('2 x Apple'), lessThan(newHeading));
      expect(text.indexOf('1 x Banana'), greaterThan(newHeading));
    });

    test('additions alone print no VOID heading', () async {
      final text = printedText(await buildKitchenTicketBuffer(ticket(
        newItems: [item('Banana', 1)],
      )));

      expect(text, contains('NEW PRODUCTS'));
      // An empty VOID is a cook stopping mid-service to work out what was
      // cancelled. Nothing was.
      expect(text, isNot(contains('VOID\n')));
      expect(text, contains('1 x Banana'));
    });

    test('cancellations alone print no NEW PRODUCTS heading', () async {
      final text = printedText(await buildKitchenTicketBuffer(ticket(
        voided: [item('Apple', 2)],
      )));

      expect(text, contains('VOID'));
      expect(text, isNot(contains('NEW PRODUCTS')));
      expect(text, contains('2 x Apple'));
    });

    test('a first ticket carries no headings at all', () async {
      // The first press is the whole order, not an amendment, so the paper is
      // the ticket the kitchen has always been handed.
      final text = printedText(await buildKitchenTicketBuffer(ticket(
        newItems: [item('Apple', 4), item('Burger', 2)],
        amendment: false,
      )));

      expect(text, contains('KITCHEN'));
      expect(text, isNot(contains('NEW PRODUCTS')));
      expect(text, isNot(contains('VOID')));
      expect(text, contains('4 x Apple'));
      expect(text, contains('2 x Burger'));
    });

    test('the sections survive the buildReceiptBuffer dispatch', () async {
      // Every printer path goes through buildReceiptBuffer, so the sections
      // have to reach paper without each call site knowing about kitchen
      // tickets.
      final text = printedText(await buildReceiptBuffer(ticket(
        voided: [item('Apple', 2)],
        newItems: [item('Banana', 1)],
      )));

      expect(text, contains('VOID'));
      expect(text, contains('NEW PRODUCTS'));
    });

    test('an amendment ticket still carries no money', () async {
      final text = printedText(await buildKitchenTicketBuffer(ticket(
        voided: [item('Apple', 2)],
        newItems: [item('Banana', 1)],
      )));

      expect(text, isNot(contains('Rs')));
      expect(text, isNot(contains('Total')));
      expect(text, contains('** KITCHEN COPY **'));
    });
  });
}
