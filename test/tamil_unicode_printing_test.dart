import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_frontend/constants/app_fonts.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/printing/label_printer_commands.dart';
import 'package:flutter_frontend/printing/unicode_rasterizer.dart';
import 'package:flutter_frontend/widgets/thermal_receipt_preview.dart';

const List<int> _gsV0 = [0x1d, 0x76, 0x30, 0x00];

bool _containsBytes(Uint8List haystack, List<int> needle) {
  if (needle.isEmpty || haystack.length < needle.length) return false;
  for (var i = 0; i <= haystack.length - needle.length; i++) {
    var matched = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        matched = false;
        break;
      }
    }
    if (matched) return true;
  }
  return false;
}

ReceiptData _tamilReceipt(String paperSize, {PrintDocument doc = PrintDocument.receipt}) {
  return ReceiptData(
    businessName: 'IQ Cafe ஐக்யூ கஃபே',
    addrLine1: '123 Anna Salai',
    paperSize: paperSize,
    document: doc,
    order: ReceiptOrder(
      orderNumber: 'ORD-2026',
      status: 'Completed',
      orderType: 'DineIn',
      tableName: 'Table T1',
      pax: 2,
      subtotal: 140,
      total: 147,
      payableAmount: 147,
      paymentMethod: 'Cash',
      createdAt: DateTime(2026, 12, 31, 16, 30),
    ),
    items: const [
      ReceiptItem(
        cartItemId: 1,
        productId: 10,
        name: 'Parotta பரோட்டா',
        quantity: 2,
        lineTotal: 100,
        selectedModifiers: [
          ReceiptSubItem(id: 1, name: 'Extra சால்னா', price: 20),
        ],
        notes: 'குறைவான காரம் (Less spicy)',
      ),
      ReceiptItem(
        cartItemId: 2,
        productId: 11,
        name: 'இட்லி (2 Pcs)',
        quantity: 1,
        lineTotal: 40,
      ),
    ],
  );
}

void main() {
  test('needsUnicodeRaster accurately detects Tamil & mixed text while preserving pure ASCII', () {
    expect(needsUnicodeRaster('Margherita Pizza'), isFalse);
    expect(needsUnicodeRaster('Extra Cheese (+₹20.00)'), isFalse);
    expect(needsUnicodeRaster('• Cold Coffee - Rs 120.00'), isFalse);

    expect(needsUnicodeRaster('பரோட்டா'), isTrue);
    expect(needsUnicodeRaster('Parotta பரோட்டா'), isTrue);
    expect(needsUnicodeRaster('Extra சால்னா'), isTrue);
    expect(needsUnicodeRaster('பரோட்டா (2 Pcs)'), isTrue);
  });

  test('Order, Kitchen, and Void receipts rasterize Tamil/mixed names into GS v 0 without leaking raw UTF-8 Tamil bytes', () async {
    final rawTamilUtf8 = utf8.encode('பரோட்டா');
    final rawModUtf8 = utf8.encode('சால்னா');

    for (final paperSize in [PaperSize.mm58, PaperSize.mm80]) {
      for (final doc in [
        PrintDocument.receipt,
        PrintDocument.kitchenTicket,
        PrintDocument.voidTicket,
      ]) {
        final buf = await buildReceiptBuffer(_tamilReceipt(paperSize, doc: doc));
        expect(_containsBytes(buf, _gsV0), isTrue,
            reason: '$paperSize $doc must emit GS v 0 raster bitmap for Tamil');
        expect(_containsBytes(buf, rawTamilUtf8), isFalse,
            reason: '$paperSize $doc must not send raw UTF-8 Tamil product bytes');
        expect(_containsBytes(buf, rawModUtf8), isFalse,
            reason: '$paperSize $doc must not send raw UTF-8 Tamil modifier bytes');
        // Every GS v 0 raster bitmap must end with CR (0x0D) so parsers like
        // escpresso clear binary mode and do not drop the following dashed line.
        for (var i = 0; i + 7 < buf.length; i++) {
          if (buf[i] == 0x1d && buf[i + 1] == 0x76 && buf[i + 2] == 0x30 && buf[i + 3] == 0x00) {
            final wBytes = buf[i + 4] + (buf[i + 5] << 8);
            final hPx = buf[i + 6] + (buf[i + 7] << 8);
            final endIdx = i + 8 + (wBytes * hPx);
            expect(endIdx < buf.length && buf[endIdx] == 0x0d, isTrue,
                reason: '$paperSize $doc GS v 0 bitmap must be followed by CR (0x0D)');
            i = endIdx;
          }
        }
      }
    }
  });

  test('Pure English receipt emits no GS v 0 bitmap when no logo is attached', () async {
    final englishReceipt = ReceiptData(
      businessName: 'IQ Test Cafe',
      paperSize: PaperSize.mm58,
      document: PrintDocument.receipt,
      order: ReceiptOrder(
        orderNumber: 'ORD-100',
        status: 'Completed',
        orderType: 'QuickSale',
        subtotal: 100,
        total: 100,
        payableAmount: 100,
        paymentMethod: 'Cash',
        createdAt: DateTime(2026, 12, 31, 16, 30),
      ),
      items: const [
        ReceiptItem(
          cartItemId: 1,
          productId: 1,
          name: 'Classic Burger',
          quantity: 1,
          lineTotal: 100,
        ),
      ],
    );
    final buf = await buildReceiptBuffer(englishReceipt);
    expect(_containsBytes(buf, _gsV0), isFalse);
  });

  test('Product and Category async thermal reports rasterize Tamil names', () async {
    final prodBuf = await buildProductReportAsync(
      businessName: 'IQ Cafe',
      targetDate: '2026-12-31',
      categories: const [
        {
          'category_name': 'டிபன் Tiffin',
          'products': [
            {'product_name': 'Parotta பரோட்டா', 'qty_sold': 5, 'net_sales': 250},
          ],
        },
      ],
      summary: const {'total_qty': 5, 'total_sales': 250},
      paperSize: PaperSize.mm80,
    );
    expect(_containsBytes(prodBuf, _gsV0), isTrue);
    expect(_containsBytes(prodBuf, utf8.encode('பரோட்டா')), isFalse);

    final catBuf = await buildCategoryReportAsync(
      businessName: 'IQ Cafe',
      targetDate: '2026-12-31',
      categories: const [
        {
          'category_name': 'டிபன் Tiffin',
          'products': [
            {'product_name': 'இட்லி', 'qty_sold': 3, 'net_sales': 90},
          ],
        },
      ],
      summary: const {'total_qty': 3, 'total_sales': 90},
      paperSize: PaperSize.mm58,
    );
    expect(_containsBytes(catBuf, _gsV0), isTrue);
    expect(_containsBytes(catBuf, utf8.encode('இட்லி')), isFalse);
  });

  test('Product Report with modifiers pins Tamil product and modifier rows to 4 columns without wrapping Price', () async {
    final lines = buildProductReportLines(
      businessName: 'New Account',
      targetDate: '2027-01-01',
      showProductWithModifier: true,
      paperSize: PaperSize.mm80,
      categories: const [
        {
          'category_name': 'Tamil products',
          'products': [
            {
              'product_name': 'Barotta பரோட்டா',
              'qty_sold': 5,
              'return_qty': 0,
              'net_amount': 77.00,
              'modifiers': [
                {'modifier_name': 'extra சால்னா', 'qty_sold': 4, 'net_amount': 12.00},
              ],
            },
            {
              'product_name': 'சால்னா',
              'qty_sold': 1,
              'return_qty': 0,
              'net_amount': 8.00,
            },
          ],
        },
      ],
      summary: const {'total_qty': 6, 'total_sales': 85.00},
    );

    final withCols = lines.where((l) => l.reportColumns != null).toList();
    expect(withCols.length, 3);
    expect(withCols[0].reportColumns!.item, 'Barotta பரோட்டா');
    expect(withCols[0].reportColumns!.price, 'Rs 65.00');
    expect(withCols[1].reportColumns!.isModifier, isTrue);
    expect(withCols[1].reportColumns!.item, '> extra சால்னா');
    expect(withCols[1].reportColumns!.price, 'Rs 12.00');
    expect(withCols[2].reportColumns!.item, 'சால்னா');
    expect(withCols[2].reportColumns!.price, 'Rs 8.00');

    // Verify rendered GS v 0 bitmaps stay single-line height (no wrapped Price).
    for (final paper in [PaperSize.mm80, PaperSize.mm58]) {
      final buf = await buildProductReportAsync(
        businessName: 'New Account',
        targetDate: '2027-01-01',
        showProductWithModifier: true,
        paperSize: paper,
        categories: const [
          {
            'category_name': 'Tamil products',
            'products': [
              {
                'product_name': 'Barotta பரோட்டா',
                'qty_sold': 5,
                'return_qty': 0,
                'net_amount': 77.00,
                'modifiers': [
                  {'modifier_name': 'extra சால்னா', 'qty_sold': 4, 'net_amount': 12.00},
                ],
              },
              {
                'product_name': 'சால்னா',
                'qty_sold': 1,
                'return_qty': 0,
                'net_amount': 8.00,
              },
            ],
          },
        ],
        summary: const {'total_qty': 6, 'total_sales': 85.00},
      );
      expect(_containsBytes(buf, _gsV0), isTrue);
      expect(_containsBytes(buf, utf8.encode('பரோட்டா')), isFalse);
      expect(_containsBytes(buf, utf8.encode('சால்னா')), isFalse);
      // Extract every GS v 0 bitmap height and ensure none doubled from a wrapped Price.
      for (var i = 0; i + 7 < buf.length; i++) {
        if (buf[i] == 0x1d && buf[i + 1] == 0x76 && buf[i + 2] == 0x30 && buf[i + 3] == 0x00) {
          final wBytes = buf[i + 4] + (buf[i + 5] << 8);
          final hPx = buf[i + 6] + (buf[i + 7] << 8);
          // Under headless Ahem (square 1em glyphs), 58mm's 160px item column can wrap
          // a 15-char name to 2 lines (~42px), while Price is locked to maxLines: 1.
          final maxH = paper == PaperSize.mm58 ? 48 : 42;
          expect(hPx, lessThanOrEqualTo(maxH), reason: '$paper bitmap row wrapped unexpectedly: h=$hPx');
          i += 7 + (wBytes * hPx);
        }
      }
    }
  });

  test('TSPL & ESC/POS product labels and barcode stickers rasterize Tamil names', () async {
    final labels = [
      ProductLabelItem(
        orderNumber: 'ORD-55',
        unitIndex: 1,
        totalUnits: 1,
        productName: 'Parotta பரோட்டா',
        customizationLines: const ['Extra சால்னா'],
        unitPrice: 70,
        destination: 'Table T1',
        timestamp: DateTime(2026, 12, 31, 16, 30),
        businessName: 'IQ Cafe',
      ),
    ];

    final tsplBuf = await buildProductLabelsBytesAsync(
      labels,
      protocol: 'tspl',
      widthMm: 40,
      heightMm: 30,
    );
    expect(_containsBytes(tsplBuf, utf8.encode('BITMAP ')), isTrue);
    expect(_containsBytes(tsplBuf, utf8.encode('பரோட்டா')), isFalse);

    final escBuf = await buildProductLabelsBytesAsync(
      labels,
      protocol: 'escpos',
    );
    expect(_containsBytes(escBuf, _gsV0), isTrue);
    expect(_containsBytes(escBuf, utf8.encode('பரோட்டா')), isFalse);

    final barcodeBuf = await buildBarcodeStickersTsplBufferAsync(
      const [
        BarcodeStickerLabel(
          productName: 'Parotta பரோட்டா',
          sku: 'PAR001',
          price: 50,
        ),
      ],
      widthMm: 40,
      heightMm: 30,
      showProductPrice: true,
    );
    expect(_containsBytes(barcodeBuf, utf8.encode('BITMAP ')), isTrue);
    expect(_containsBytes(barcodeBuf, utf8.encode('BARCODE ')), isTrue);
    expect(_containsBytes(barcodeBuf, utf8.encode('பரோட்டா')), isFalse);
  });

  testWidgets('ThermalReceiptPreview renders mixed English + Tamil with NotoSansTamil fallback',
      (tester) async {
    final lines = const [
      ThermalReceiptLine('1x Parotta பரோட்டா  Rs 50.00'),
      ThermalReceiptLine('  > Extra சால்னா (+Rs 20.00)'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ThermalReceiptPreview(lines: lines, paperSize: PaperSize.mm80),
        ),
      ),
    );
    await tester.pump();
    final widget = tester.widget<Text>(find.text('1x Parotta பரோட்டா  Rs 50.00'));
    expect(widget.style?.fontFamilyFallback, contains(kTamilFontFamily));
  });
}
