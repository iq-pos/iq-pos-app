// Byte-for-byte parity check between the Dart ESC/POS builder and the original
// JavaScript one (`electron/printing/escpos.js`).
//
// The expected hex strings were produced by running the untouched JavaScript
// `buildReceiptBuffer` over the same inputs. Any layout, spacing, rounding or
// command-byte drift in the Dart port makes these tests fail.
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';

String _hex(List<int> bytes) {
  final sb = StringBuffer();
  for (final b in bytes) {
    sb.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Dine-In receipt (80mm, tax + discount + combo + modifiers)', () async {
    final receipt = ReceiptData(
      businessName: 'Siva Stores',
      addrLine1: '12 Main Street',
      addrLine2: 'City Centre',
      addrLine4: 'Tamil Nadu - 641001',
      phoneNumber: '+91 98765 43210',
      paperSize: PaperSize.mm80,
      order: ReceiptOrder(
        orderNumber: 'ORD-1042',
        status: 'Completed',
        createdAt: DateTime.parse('2026-07-30T14:05:09'),
        subtotal: 1250.5,
        discount: 125.05,
        taxAmount: 56.27,
        taxPercentage: 5,
        total: 1181.72,
      ),
      items: const [
        ReceiptItem(
          cartItemId: 1,
          quantity: 2,
          name: 'Chicken Biryani Family Combo Pack Large',
          lineTotal: 900,
          comboItems: [
            ReceiptSubItem(id: 1, name: 'Chicken 65'),
            ReceiptSubItem(id: 2, name: 'Raita'),
          ],
        ),
        ReceiptItem(
          cartItemId: 2,
          quantity: 1,
          name: 'Masala Tea',
          lineTotal: 350.5,
          selectedModifiers: [
            ReceiptSubItem(id: 1, name: 'Extra Sugar (x2)'),
            ReceiptSubItem(id: 2, name: 'Less Milk'),
          ],
        ),
      ],
    );

    expect(_hex(await buildReceiptBuffer(receipt)), _dineIn80);
  });

  test('Quick Sale receipt (58mm, no tax, no discount)', () async {
    final receipt = ReceiptData(
      businessName: 'Siva Stores',
      paperSize: PaperSize.mm58,
      order: ReceiptOrder(
        orderNumber: 'ORD-0007',
        status: 'Pending',
        createdAt: DateTime.parse('2026-01-05T09:03:04'),
        subtotal: 100,
        discount: 0,
        taxAmount: 0,
        taxPercentage: 0,
        total: 100,
      ),
      items: const [
        ReceiptItem(
          cartItemId: 1,
          quantity: 1,
          name: 'Sample item',
          lineTotal: 100,
        ),
      ],
    );

    expect(_hex(await buildReceiptBuffer(receipt)), _quickSale58);
  });

  test('Fractional tax percentage and empty business name', () async {
    final receipt = ReceiptData(
      businessName: '',
      paperSize: PaperSize.mm80,
      order: ReceiptOrder(
        orderNumber: 'TEST-0001',
        createdAt: DateTime.parse('2026-12-31T23:59:59'),
        subtotal: 999.99,
        discount: 0.5,
        taxAmount: 12.345,
        taxPercentage: 12.5,
        total: 1011.835,
      ),
      items: const [
        ReceiptItem(cartItemId: 1, quantity: 10, name: 'X', lineTotal: 0),
      ],
    );

    expect(_hex(await buildReceiptBuffer(receipt)), _fractionalTax);
  });

  group('column helpers match the JS originals', () {
    test('itemRow widths', () {
      expect(itemRow('Qty', 'Product Name', 'Price', 48).length, 48);
      expect(itemRow('Qty', 'Product Name', 'Price', 32).length, 32);
      // Long names are clipped, never wrapped.
      expect(
        itemRow('2x', 'Chicken Biryani Family Combo Pack Large',
            'Rs 900.00', 48),
        '2x   Chicken Biryani Family Combo P    Rs 900.00',
      );
    });

    test('padLine keeps at least one space', () {
      expect(padLine('a' * 30, 'b' * 30, 48), '${'a' * 30} ${'b' * 30}');
    });

    test('formatMoney matches Number(x).toFixed(2)', () {
      expect(formatMoney(null), 'Rs 0.00');
      expect(formatMoney(0), 'Rs 0.00');
      expect(formatMoney(1250.5), 'Rs 1250.50');
    });

    test('tax percentage renders like a JS Number', () {
      expect(jsNumberToString(5), '5');
      expect(jsNumberToString(5.0), '5');
      expect(jsNumberToString(12.5), '12.5');
    });
  });
}

const _dineIn80 =
    '1b401d4c00001b61011b4501536976612053746f7265730a1b45001b61013132204d61696e205374726565740a1b6101436974792043656e7472650a1b610154616d696c204e616475202d203634313030310a1b61012b39312039383736352034333231300a2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b6100446174653a2033302f30372f3230323620202020202020202020202020202020202054696d653a2031343a30353a30390a2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b61014f52442d313034320a2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b45014f7264657220526563656970740a1b45002d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b61001b4501517479202050726f64756374204e616d65202020202020202020202020202020202020202020202020202050726963650a1b45002d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a3278202020436869636b656e2042697279616e692046616d696c7920436f6d626f2050202020205273203930302e30300a20203e20436869636b656e2036350a20203e2052616974610a31782020204d6173616c61205465612020202020202020202020202020202020202020202020205273203335302e35300a20203e20457874726120537567617220287832290a20203e204c657373204d696c6b0a2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a537562746f74616c202020202020202020202020202020202020202020202020202020202020527320313235302e35300a54617820283525292020202020202020202020202020202020202020202020202020202020202b2052732035362e32370a446973636f756e7420202020202020202020202020202020202020202020202020202020202d205273203132352e30350a1b4501546f74616c202020202020202020202020202020202020202020202020202020202020202020527320313138312e37320a1b45002d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b61011b45015468616e6b20596f75210a1b4500506f776572656420627920495120504f530a0a0a0a1d564103';

const _quickSale58 =
    '1b401d4c00001b61011b4501536976612053746f7265730a1b45002d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b6100446174653a2030352f30312f32303236202054696d653a2030393a30333a30340a2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b61014f52442d303030370a2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b45014f7264657220526563656970740a1b45002d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b61001b4501517479202050726f64756374204e616d652020202020202020202050726963650a1b45002d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a317820202053616d706c65206974656d20202020202020205273203130302e30300a2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a537562746f74616c2020202020202020202020202020205273203130302e30300a1b4501546f74616c2020202020202020202020202020202020205273203130302e30300a1b45002d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b61011b45015468616e6b20596f75210a1b4500506f776572656420627920495120504f530a0a0a0a1d564103';

const _fractionalTax =
    '1b401d4c00001b61011b450153746f72650a1b45002d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b6100446174653a2033312f31322f3230323620202020202020202020202020202020202054696d653a2032333a35393a35390a2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b6101544553542d303030310a2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b45014f7264657220526563656970740a1b45002d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b61001b4501517479202050726f64756374204e616d65202020202020202020202020202020202020202020202020202050726963650a1b45002d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a3130782020582020202020202020202020202020202020202020202020202020202020202020202020527320302e30300a2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a537562746f74616c202020202020202020202020202020202020202020202020202020202020205273203939392e39390a546178202831322e3525292020202020202020202020202020202020202020202020202020202b2052732031322e33350a446973636f756e74202020202020202020202020202020202020202020202020202020202020202d20527320302e35300a1b4501546f74616c202020202020202020202020202020202020202020202020202020202020202020527320313031312e38340a1b45002d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d2d0a1b61011b45015468616e6b20596f75210a1b4500506f776572656420627920495120504f530a0a0a0a1d564103';
