// Covers the store-logo rasteriser, the one part of the ESC/POS builder the
// golden byte tests cannot exercise (the JavaScript original needs Electron's
// `nativeImage` to run).
//
// Checks the same invariants the JS `convertLogoToEscPos` guarantees: a
// `GS v 0` header sized for a 160x160 block, followed by exactly
// widthBytes * height image bytes and a trailing newline.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';

/// A 4x4 fully opaque black PNG.
const _blackPng =
    'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAYAAACp8Z5+AAAAEUlEQVR4nGNgYGD4j4ZJFQAABloP8SzApEkAAAAASUVORK5CYII=';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an opaque black logo rasterises to a full 160x160 bit-image', () async {
    final bytes = await convertLogoToEscPos(base64Decode(_blackPng));

    const widthBytes = 20; // ceil(160 / 8)
    const height = 160;

    // GS v 0, mode 0, xL xH yL yH
    expect(bytes.sublist(0, 8), [0x1d, 0x76, 0x30, 0x00, 20, 0, 160, 0]);
    expect(bytes.length, 8 + widthBytes * height + 1);
    expect(bytes.last, 0x0a);

    // Every pixel is black, so every image byte has all 8 bits set.
    final image = bytes.sublist(8, bytes.length - 1);
    expect(image.every((b) => b == 0xff), isTrue);
  });

  test('a missing or unreadable logo contributes no bytes', () async {
    expect(await convertLogoToEscPos(null), isEmpty);
    expect(await convertLogoToEscPos(base64Decode('AAECAwQF')), isEmpty);
  });

  test('a logo is emitted centered, before the store name', () async {
    final receipt = ReceiptData(
      businessName: 'Siva Stores',
      logoBytes: base64Decode(_blackPng),
      paperSize: PaperSize.mm80,
      order: ReceiptOrder(
        orderNumber: 'ORD-1',
        createdAt: DateTime.parse('2026-07-30T14:05:09'),
        subtotal: 100,
        total: 100,
      ),
      items: const [
        ReceiptItem(cartItemId: 1, quantity: 1, name: 'Item', lineTotal: 100),
      ],
    );

    final buffer = await buildReceiptBuffer(receipt);

    // ESC @ , GS L 0 0 , ESC a 1 , GS v 0 …
    expect(buffer.sublist(0, 14), [
      0x1b, 0x40, //           INIT
      0x1d, 0x4c, 0x00, 0x00, // SET_LEFT_MARGIN_ZERO
      0x1b, 0x61, 0x01, //     ALIGN_CENTER
      0x1d, 0x76, 0x30, 0x00, 20, // GS v 0 raster header
    ]);
  });
}
