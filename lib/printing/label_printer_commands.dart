import 'dart:convert';
import 'dart:typed_data';

import '../models/printer_settings_model.dart';
import '../models/receipt_model.dart';
import '../widgets/barcode_view.dart' show canEncodeCode39;
import 'esc_pos.dart';
import 'unicode_rasterizer.dart';

// ══════════════════════════════════════════════════════
//  30 × 50 MM USB PRODUCT LABEL BUILDER
//
//  Used ONLY by USB printers switched into Label Printer mode
//  (`labelPrinterToggle == false`). Completely independent of LAN printers,
//  regular Order/Kitchen receipt templates, and the SKU barcode strip tool.
// ══════════════════════════════════════════════════════

const int _esc = 0x1b;
const int _gs = 0x1d;

/// Standard thermal dot density assumed by POS label printers (203 dpi = 8 dots/mm).
const int labelDotsPerMm = 8;

/// Legacy fallback constants kept for backwards compatibility; runtime callers
/// pass explicit `widthMm` / `heightMm` from [UsbLabelSize].
const int labelWidthMm = 40;
const int labelHeightMm = 30;

/// ESC/POS character columns matching ~30–40 mm width.
const int labelEscPosColumns = 20;

/// Safety cap so malformed/huge quantities cannot lock up a USB queue.
const int _maxLabelsPerLineItem = 100;

/// Supported wire protocols for USB 30 × 50 mm label printers.
class UsbLabelProtocol {
  UsbLabelProtocol._();

  static const String tspl = 'tspl';
  static const String escpos = 'escpos';

  static String normalize(String? raw) {
    final v = (raw ?? '').trim().toLowerCase();
    return v == escpos ? escpos : tspl;
  }

  static String displayName(String protocol) => normalize(protocol) == escpos
      ? 'ESC/POS (30×50 mm Thermal)'
      : 'TSPL (30×50 mm Sticker)';
}

/// One physical 30 × 50 mm sticker label representing a single product unit.
class ProductLabelItem {
  final String productName;
  final String orderNumber;
  final String destination;
  final double unitPrice;
  final int unitIndex;
  final int totalUnits;
  final List<String> customizationLines;
  final String businessName;
  final DateTime timestamp;

  const ProductLabelItem({
    required this.productName,
    required this.orderNumber,
    required this.destination,
    required this.unitPrice,
    this.unitIndex = 1,
    this.totalUnits = 1,
    this.customizationLines = const [],
    this.businessName = '',
    required this.timestamp,
  });

  String get unitCounterTag => '$unitIndex/$totalUnits';
}

/// Returns true for refund documents/items that must NOT trigger product labels.
bool isRefundReceiptData(ReceiptData receipt) {
  final status = (receipt.order.status ?? '').trim().toUpperCase();
  if (status.startsWith('REFUND')) return true;
  if (receipt.document == PrintDocument.voidTicket) return true;
  if (receipt.items.isEmpty) return true;
  final active = extractNonRefundedItems(receipt.items);
  if (active.isEmpty) return true;
  if (active.every((i) => i.name.trim().toUpperCase().endsWith('(REFUND)'))) {
    return true;
  }
  return false;
}

/// Extracts non-refunded quantities from [items].
List<ReceiptItem> extractNonRefundedItems(List<ReceiptItem> items) {
  return ReceiptData.partitionItemsForDisplay(items)
      .where((i) => !i.isRefunded && i.quantity > 0)
      .toList();
}

/// Expands a [ReceiptData] into individual product labels (one sticker per unit).
///
/// Honors [showModifiers] and [showModifierPrice] independently from
/// `LabelPrintingSettings`.
List<ProductLabelItem> buildProductLabelsFromReceipt(
  ReceiptData receipt, {
  bool showModifiers = true,
  bool showModifierPrice = false,
}) {
  if (isRefundReceiptData(receipt)) return const [];

  final activeItems = extractNonRefundedItems(receipt.items);
  if (activeItems.isEmpty) return const [];

  final order = receipt.order;
  final orderNum = (order.orderNumber ?? '').trim().isNotEmpty
      ? order.orderNumber!.trim()
      : 'ORDER';
  final destination = _resolveDestination(order);
  final businessName = (receipt.businessName ?? '').trim();
  final timestamp = order.createdAt ?? DateTime.now();

  final labels = <ProductLabelItem>[];
  for (final item in activeItems) {
    final totalQty = item.quantity.clamp(1, _maxLabelsPerLineItem);
    final unitPrice = item.quantity > 0 ? (item.lineTotal / item.quantity) : 0.0;
    final customizations = showModifiers
        ? _collectCustomizationLines(
            item,
            showModifierPrice: showModifierPrice,
          )
        : const <String>[];

    for (var unit = 1; unit <= totalQty; unit++) {
      labels.add(
        ProductLabelItem(
          productName: item.name.trim().isEmpty ? 'Item' : item.name.trim(),
          orderNumber: orderNum,
          destination: destination,
          unitPrice: unitPrice,
          unitIndex: unit,
          totalUnits: totalQty,
          customizationLines: customizations,
          businessName: businessName,
          timestamp: timestamp,
        ),
      );
    }
  }
  return labels;
}

/// Builds a sample 30 × 50 mm label payload for "Test label" on a USB label printer.
ReceiptData buildSampleProductLabelReceipt(PrinterSettings printer) {
  return ReceiptData(
    businessName:
        printer.businessName.trim().isNotEmpty ? printer.businessName.trim() : 'IQ POS',
    order: ReceiptOrder(
      orderNumber: 'TEST-01',
      status: 'label test',
      subtotal: 150,
      total: 150,
      orderType: 'QuickSale',
      createdAt: DateTime.now(),
    ),
    items: const [
      ReceiptItem(
        cartItemId: 0,
        quantity: 1,
        name: 'Cold Coffee 350ml',
        lineTotal: 150,
        selectedModifiers: [
          ReceiptSubItem(id: 0, name: 'Less Sugar'),
          ReceiptSubItem(id: 1, name: 'Extra Ice', price: 20),
        ],
      ),
    ],
    paperSize: printer.paperSize,
    document: PrintDocument.receipt,
  );
}

/// Encodes [labels] using the printer's configured protocol (`tspl` or `escpos`)
/// and separate [widthMm] × [heightMm] label dimensions.
Uint8List buildProductLabelsBytes(
  List<ProductLabelItem> labels, {
  String protocol = UsbLabelProtocol.tspl,
  int widthMm = 40,
  int heightMm = 30,
}) {
  if (labels.isEmpty) return Uint8List(0);
  return UsbLabelProtocol.normalize(protocol) == UsbLabelProtocol.escpos
      ? buildProductLabelsEscPosBuffer(labels)
      : buildProductLabelsTsplBuffer(
          labels,
          widthMm: widthMm,
          heightMm: heightMm,
        );
}

/// Async variant of [buildProductLabelsBytes] that rasterizes Tamil or other
/// non-ASCII product/modifier text into TSPL `BITMAP` or ESC/POS `GS v 0`
/// bitmaps while keeping pure ASCII labels byte-for-byte identical.
Future<Uint8List> buildProductLabelsBytesAsync(
  List<ProductLabelItem> labels, {
  String protocol = UsbLabelProtocol.tspl,
  int widthMm = 40,
  int heightMm = 30,
}) async {
  if (labels.isEmpty) return Uint8List(0);
  final hasUnicode = labels.any(
    (l) =>
        needsUnicodeRaster(l.productName) ||
        needsUnicodeRaster(l.destination) ||
        needsUnicodeRaster(l.businessName) ||
        l.customizationLines.any(needsUnicodeRaster),
  );
  if (!hasUnicode) {
    return buildProductLabelsBytes(
      labels,
      protocol: protocol,
      widthMm: widthMm,
      heightMm: heightMm,
    );
  }
  return UsbLabelProtocol.normalize(protocol) == UsbLabelProtocol.escpos
      ? buildProductLabelsEscPosBufferAsync(labels)
      : buildProductLabelsTsplBufferAsync(
          labels,
          widthMm: widthMm,
          heightMm: heightMm,
        );
}

/// Builds TSPL2 commands with `BITMAP` rasterization for labels containing
/// Tamil or other non-ASCII product/modifier names.
Future<Uint8List> buildProductLabelsTsplBufferAsync(
  List<ProductLabelItem> labels, {
  int widthMm = 40,
  int heightMm = 30,
}) async {
  if (labels.isEmpty) return Uint8List(0);

  final effectiveW = widthMm > 0 ? widthMm : 40;
  final effectiveH = heightMm > 0 ? heightMm : 30;
  final wDots = effectiveW * labelDotsPerMm;
  final hDots = effectiveH * labelDotsPerMm;
  const int leftInset = 14;
  final int rightSafeEdge = (wDots - 22).clamp(leftInset + 80, wDots - 14);
  final int contentWidth = rightSafeEdge - leftInset;
  final int bitmapWidthPx = ((contentWidth ~/ 8) * 8).clamp(80, wDots - 16);
  final font1MaxChars = (contentWidth ~/ 9).clamp(16, 56);
  final footerDividerY = (hDots - 48).clamp(112, hDots - 46);
  final footerPriceY = footerDividerY + 5;
  final footerTimeY = footerDividerY + 26;

  final chunks = <Uint8List>[
    _ascii('SIZE $effectiveW mm,$effectiveH mm\r\n'),
    _ascii('GAP 2 mm,0 mm\r\n'),
    _ascii('DIRECTION 1\r\n'),
    _ascii('REFERENCE 0,0\r\n'),
    _ascii('SET TEAR ON\r\n'),
  ];

  for (final label in labels) {
    chunks.add(_ascii('CLS\r\n'));
    chunks.add(_ascii('BOX 6,6,${wDots - 6},${hDots - 6},2\r\n'));

    final counterTag = _sanitizeTspl(label.unitCounterTag);
    final counterEstPx = counterTag.length * 13 + 2;
    final counterX = (rightSafeEdge - counterEstPx)
        .clamp(wDots ~/ 2, rightSafeEdge - 14);
    final orderMaxChars = ((counterX - leftInset - 8) ~/ 13).clamp(4, 24);
    final orderTag =
        _clipTspl(_sanitizeTspl('#${label.orderNumber}'), orderMaxChars);
    chunks.add(_ascii('TEXT $leftInset,12,"2",0,1,1,"$orderTag"\r\n'));
    chunks.add(_ascii('TEXT $counterX,12,"2",0,1,1,"$counterTag"\r\n'));
    chunks.add(_ascii('BAR 10,36,${wDots - 20},2\r\n'));

    var cursorY = 44;
    final headingRaster = await rasterizeTextBlockToMono(
      lines: [label.productName],
      widthPx: bitmapWidthPx,
      fontSize: effectiveH >= 30 ? 22.0 : 18.0,
      bold: true,
      center: true,
      blackIsOne: false,
      maxLines: 2,
    );
    if (headingRaster != null && headingRaster.bytes.isNotEmpty) {
      final bx = ((wDots - headingRaster.width) ~/ 2).clamp(leftInset, wDots - headingRaster.width);
      chunks.add(_ascii('BITMAP $bx,$cursorY,${headingRaster.widthBytes},${headingRaster.height},0,'));
      chunks.add(headingRaster.bytes);
      chunks.add(_ascii('\r\n'));
      cursorY += headingRaster.height + 4;
    }

    final availModH = footerDividerY - 4 - cursorY - 7;
    if (label.customizationLines.isNotEmpty && availModH >= 16) {
      chunks.add(_ascii('BAR 12,$cursorY,${wDots - 24},1\r\n'));
      cursorY += 7;
      final modRaster = await rasterizeTextBlockToMono(
        lines: label.customizationLines,
        widthPx: bitmapWidthPx,
        fontSize: 15.0,
        bold: false,
        center: false,
        blackIsOne: false,
        lineGapPx: 1.0,
        maxLines: (availModH ~/ 16).clamp(1, 8),
      );
      if (modRaster != null && modRaster.bytes.isNotEmpty && modRaster.height <= availModH) {
        chunks.add(_ascii('BITMAP $leftInset,$cursorY,${modRaster.widthBytes},${modRaster.height},0,'));
        chunks.add(modRaster.bytes);
        chunks.add(_ascii('\r\n'));
      }
    }

    chunks.add(_ascii('BAR 10,$footerDividerY,${wDots - 20},2\r\n'));
    final priceMaxChars = ((wDots ~/ 2) ~/ 13).clamp(6, 12);
    final priceStr =
        _clipTspl(_sanitizeTspl(formatMoney(label.unitPrice)), priceMaxChars);
    chunks.add(_ascii('TEXT $leftInset,$footerPriceY,"2",0,1,1,"$priceStr"\r\n'));

    final priceRightEdge = leftInset + (priceStr.length * 13) + 8;
    final destAvailPx = (rightSafeEdge - priceRightEdge - 4).clamp(54, contentWidth);
    final destMaxChars = (destAvailPx ~/ 9).clamp(6, 18);
    final destShort = _clipTspl(_sanitizeTspl(label.destination), destMaxChars);
    if (destShort.isNotEmpty) {
      final destEstPx = destShort.length * 9 + 4;
      final destX = (rightSafeEdge - destEstPx)
          .clamp(priceRightEdge, rightSafeEdge - 14);
      chunks.add(_ascii('TEXT $destX,${footerPriceY + 4},"1",0,1,1,"$destShort"\r\n'));
    }

    final footerLeft = _formatShortDateTime(label.timestamp);
    final store = _sanitizeTspl(label.businessName);
    final footerText = store.isNotEmpty
        ? _clipTspl('$footerLeft - $store', font1MaxChars)
        : _clipTspl(footerLeft, font1MaxChars);
    chunks.add(_ascii('TEXT $leftInset,$footerTimeY,"1",0,1,1,"$footerText"\r\n'));
    chunks.add(_ascii('PRINT 1,1\r\n'));
  }

  return _concat(chunks);
}

/// Builds ESC/POS sticker blocks with `GS v 0` bitmap rendering for Tamil or
/// other non-ASCII product/modifier text.
Future<Uint8List> buildProductLabelsEscPosBufferAsync(
  List<ProductLabelItem> labels,
) async {
  if (labels.isEmpty) return Uint8List(0);
  const labelWidthPx = 384;
  final chunks = <Uint8List>[
    Uint8List.fromList([_esc, 0x40]),
    Uint8List.fromList([_gs, 0x4c, 0x00, 0x00]),
  ];
  final borderTop = '+${'-' * (labelEscPosColumns - 2)}+\n';
  final divider = '${'-' * labelEscPosColumns}\n';
  final alignLeft = Uint8List.fromList([_esc, 0x61, 0x00]);
  final boldOn = Uint8List.fromList([_esc, 0x45, 0x01]);
  final boldOff = Uint8List.fromList([_esc, 0x45, 0x00]);
  final cut = Uint8List.fromList([_gs, 0x56, 0x41, 0x03]);

  for (final label in labels) {
    final header = _padColumns(
      _clipTspl(_sanitizeEscPos('#${label.orderNumber}'), 13),
      label.unitCounterTag,
      labelEscPosColumns,
    );
    chunks.addAll([
      alignLeft,
      _ascii(borderTop),
      boldOn,
      _ascii('$header\n'),
      boldOff,
    ]);
    if (needsUnicodeRaster(label.destination)) {
      final destRaster = await rasterizeTextBlockToMono(
        lines: [label.destination],
        widthPx: labelWidthPx,
        fontSize: 18.0,
        blackIsOne: true,
        maxLines: 2,
      );
      if (destRaster != null && destRaster.bytes.isNotEmpty) {
        chunks.add(monoRasterToEscPos(destRaster));
      }
    } else {
      chunks.add(_ascii('${_clipTspl(_sanitizeEscPos(label.destination), labelEscPosColumns)}\n'));
    }
    chunks.add(_ascii(divider));

    final nameRaster = await rasterizeTextBlockToMono(
      lines: [label.productName],
      widthPx: labelWidthPx,
      fontSize: 24.0,
      bold: true,
      center: true,
      blackIsOne: true,
      maxLines: 3,
    );
    if (nameRaster != null && nameRaster.bytes.isNotEmpty) {
      chunks.add(monoRasterToEscPos(nameRaster));
    }

    for (final line in label.customizationLines) {
      if (needsUnicodeRaster(line)) {
        final modRaster = await rasterizeTextBlockToMono(
          lines: [line],
          widthPx: labelWidthPx,
          fontSize: 18.0,
          blackIsOne: true,
          maxLines: 3,
        );
        if (modRaster != null && modRaster.bytes.isNotEmpty) {
          chunks.add(monoRasterToEscPos(modRaster));
        }
      } else {
        chunks.add(_ascii('${_sanitizeEscPos(line)}\n'));
      }
    }

    chunks.add(_ascii(divider));
    final priceRow = _padColumns(
      _sanitizeEscPos(formatMoney(label.unitPrice)),
      label.totalUnits > 1 ? '(${label.unitIndex}/${label.totalUnits})' : 'QTY 1',
      labelEscPosColumns,
    );
    chunks.addAll([
      boldOn,
      _ascii('$priceRow\n'),
      boldOff,
      _ascii('${_clipTspl(_formatShortDateTime(label.timestamp), labelEscPosColumns)}\n'),
      _ascii(borderTop),
      _ascii('\n\n'),
      cut,
    ]);
  }
  return _concat(chunks);
}

/// Async variant of [buildBarcodeStickersTsplBuffer] that renders Tamil or
/// other non-ASCII product names as a TSPL `BITMAP` above the Code 39 barcode.
Future<Uint8List> buildBarcodeStickersTsplBufferAsync(
  List<BarcodeStickerLabel> stickers, {
  int widthMm = 40,
  int heightMm = 30,
  bool showProductPrice = false,
}) async {
  final printable = stickers.where((s) => s.isPrintable).toList();
  if (printable.isEmpty) return Uint8List(0);
  if (!printable.any((s) => needsUnicodeRaster(s.productName))) {
    return buildBarcodeStickersTsplBuffer(
      stickers,
      widthMm: widthMm,
      heightMm: heightMm,
      showProductPrice: showProductPrice,
    );
  }

  final effectiveW = widthMm > 0 ? widthMm : 40;
  final effectiveH = heightMm > 0 ? heightMm : 30;
  final wDots = effectiveW * labelDotsPerMm;
  final hDots = effectiveH * labelDotsPerMm;
  const int leftInset = 14;
  final int rightSafeEdge = (wDots - 20).clamp(leftInset + 80, wDots - 14);
  final int bitmapWidthPx = (((rightSafeEdge - leftInset) ~/ 8) * 8).clamp(80, wDots - 16);
  final font2MaxChars = ((rightSafeEdge - leftInset) ~/ 12).clamp(12, 36);
  final maxNameLines = effectiveH >= 30 ? 2 : 1;

  final chunks = <Uint8List>[
    _ascii('SIZE $effectiveW mm,$effectiveH mm\r\n'),
    _ascii('GAP 2 mm,0 mm\r\n'),
    _ascii('DIRECTION 1\r\n'),
    _ascii('REFERENCE 0,0\r\n'),
    _ascii('SET TEAR ON\r\n'),
  ];

  for (final sticker in printable) {
    chunks.add(_ascii('CLS\r\n'));
    chunks.add(_ascii('BOX 6,6,${wDots - 6},${hDots - 6},2\r\n'));

    final hasPrice =
        showProductPrice && sticker.price != null && sticker.price! > 0;
    var cursorY = 14;

    if (needsUnicodeRaster(sticker.productName)) {
      final nameRaster = await rasterizeTextBlockToMono(
        lines: [sticker.productName],
        widthPx: bitmapWidthPx,
        fontSize: effectiveH >= 30 ? 20.0 : 17.0,
        bold: true,
        center: true,
        blackIsOne: false,
        maxLines: maxNameLines,
      );
      if (nameRaster != null && nameRaster.bytes.isNotEmpty) {
        final bx = ((wDots - nameRaster.width) ~/ 2).clamp(leftInset, wDots - nameRaster.width);
        chunks.add(_ascii('BITMAP $bx,$cursorY,${nameRaster.widthBytes},${nameRaster.height},0,'));
        chunks.add(nameRaster.bytes);
        chunks.add(_ascii('\r\n'));
        cursorY += nameRaster.height + 4;
      }
    } else {
      final nameLines = _wrapText(
        _sanitizeTspl(sticker.productName),
        font2MaxChars,
        maxLines: maxNameLines,
      );
      for (final line in nameLines) {
        final linePx = line.length * 12;
        final nameX =
            ((wDots - linePx) ~/ 2).clamp(leftInset, rightSafeEdge - 12);
        chunks.add(_ascii('TEXT $nameX,$cursorY,"2",0,1,1,"$line"\r\n'));
        cursorY += 22;
      }
    }

    final int priceReserveH = hasPrice ? 30 : 0;
    final int barAreaTop = cursorY + 8;
    final int barAreaBottom = hDots - 14 - priceReserveH;
    final int availBarH = (barAreaBottom - barAreaTop).clamp(44, 108);
    final int barHeight = availBarH.clamp(44, 88);
    final int barY = barAreaTop + ((availBarH - barHeight) ~/ 2);

    final sku = _sanitizeTspl(sticker.encodedSku);
    final usableWidthDots = (wDots - 36).clamp(120, wDots);
    final geom = _chooseCode39Geometry(sku.length, usableWidthDots);
    final symWidth = _code39WidthDots(sku.length, geom.narrow, geom.wide);
    final barX = ((wDots - symWidth) ~/ 2).clamp(14, (wDots - 28).clamp(14, wDots));
    chunks.add(_ascii(
      'BARCODE $barX,$barY,"39",$barHeight,0,0,${geom.narrow},${geom.wide},"$sku"\r\n',
    ));

    if (hasPrice) {
      final priceStr =
          _clipTspl(_sanitizeTspl(formatMoney(sticker.price)), font2MaxChars);
      final pricePx = priceStr.length * 12;
      final priceX =
          ((wDots - pricePx) ~/ 2).clamp(leftInset, rightSafeEdge - 12);
      final priceY = (barY + barHeight + 8).clamp(barY + barHeight + 4, hDots - 30);
      chunks.add(_ascii('TEXT $priceX,$priceY,"2",0,1,1,"$priceStr"\r\n'));
    }

    chunks.add(_ascii('PRINT 1,1\r\n'));
  }

  return _concat(chunks);
}

/// Builds TSPL2 commands sized for die-cut product label stickers
/// at 203 dpi (8 dots/mm) with 2 mm inter-label gap.
///
/// Features:
/// - Centered large Product Name (Font `"3"`, 16x24 dots) clearly separated
///   from left-aligned modifiers (Font `"1"`, 8x12 dots).
/// - Automatic multi-label continuation (`CONT - <Product Name>`) when
///   modifiers exceed one sticker's height so nothing is cut off or hidden.
/// - Safe right-border spacing for `Table X` and `Quick Sale` destinations
///   across all label sizes.
Uint8List buildProductLabelsTsplBuffer(
  List<ProductLabelItem> labels, {
  int widthMm = 40,
  int heightMm = 30,
}) {
  if (labels.isEmpty) return Uint8List(0);

  final effectiveW = widthMm > 0 ? widthMm : 40;
  final effectiveH = heightMm > 0 ? heightMm : 30;
  final wDots = effectiveW * labelDotsPerMm;
  final hDots = effectiveH * labelDotsPerMm;

  const int leftInset = 14;
  // Inner BOX stroke sits at (wDots - 8); keeping right content inside
  // (wDots - 22) leaves >= 14 dots (~1.75mm) breathing room before the border.
  final int rightSafeEdge = (wDots - 22).clamp(leftInset + 80, wDots - 14);
  final int contentWidth = rightSafeEdge - leftInset;

  final font3MaxChars = (contentWidth ~/ 16).clamp(10, 32);
  final font1MaxChars = (contentWidth ~/ 9).clamp(16, 56);

  final footerDividerY = (hDots - 48).clamp(112, hDots - 46);
  final footerPriceY = footerDividerY + 5;
  final footerTimeY = footerDividerY + 26;

  final sb = StringBuffer()
    ..write('SIZE $effectiveW mm,$effectiveH mm\r\n')
    ..write('GAP 2 mm,0 mm\r\n')
    ..write('DIRECTION 1\r\n')
    ..write('REFERENCE 0,0\r\n')
    ..write('SET TEAR ON\r\n');

  void writeLabelFrame({
    required ProductLabelItem label,
    required String heading,
    required List<String> modChunk,
  }) {
    sb.write('CLS\r\n');
    sb.write('BOX 6,6,${wDots - 6},${hDots - 6},2\r\n');

    // Header: Order # (left) + Unit counter (right) with generous right inset
    final counterTag = _sanitizeTspl(label.unitCounterTag);
    final counterEstPx = counterTag.length * 13 + 2;
    final counterX = (rightSafeEdge - counterEstPx)
        .clamp(wDots ~/ 2, rightSafeEdge - 14);
    final orderMaxChars = ((counterX - leftInset - 8) ~/ 13).clamp(4, 24);
    final orderTag =
        _clipTspl(_sanitizeTspl('#${label.orderNumber}'), orderMaxChars);
    sb.write('TEXT $leftInset,12,"2",0,1,1,"$orderTag"\r\n');
    sb.write('TEXT $counterX,12,"2",0,1,1,"$counterTag"\r\n');

    sb.write('BAR 10,36,${wDots - 20},2\r\n');

    // Centered enlarged Product Name (or "CONT - Product Name") in Font "3" (16x24 dots)
    final nameLines = _wrapText(
      _sanitizeTspl(heading),
      font3MaxChars,
      maxLines: 2,
    );
    const int nameStartY = 44;
    const int namePitchY = 27;
    for (var i = 0; i < nameLines.length; i++) {
      final line = nameLines[i];
      final linePx = line.length * 16;
      final centeredX =
          ((wDots - linePx) ~/ 2).clamp(leftInset, rightSafeEdge - 16);
      final y = nameStartY + (i * namePitchY);
      sb.write('TEXT $centeredX,$y,"3",0,1,1,"$line"\r\n');
    }

    final nameBottomY = nameStartY + (nameLines.length * namePitchY);
    final customDivY = nameBottomY + 4;
    final modStartY = customDivY + 7;

    if (modChunk.isNotEmpty && modStartY + 14 <= footerDividerY) {
      sb.write('BAR 12,$customDivY,${wDots - 24},1\r\n');
      for (var i = 0; i < modChunk.length; i++) {
        final y = modStartY + (i * 16);
        if (y + 12 > footerDividerY - 2) break;
        sb.write('TEXT $leftInset,$y,"1",0,1,1,"${modChunk[i]}"\r\n');
      }
    }

    // Bottom footer: Divider + Price (left) + Destination (right, well inside border)
    sb.write('BAR 10,$footerDividerY,${wDots - 20},2\r\n');
    final priceMaxChars = ((wDots ~/ 2) ~/ 13).clamp(6, 12);
    final priceStr =
        _clipTspl(_sanitizeTspl(formatMoney(label.unitPrice)), priceMaxChars);
    sb.write('TEXT $leftInset,$footerPriceY,"2",0,1,1,"$priceStr"\r\n');

    final priceRightEdge = leftInset + (priceStr.length * 13) + 8;
    final destAvailPx = (rightSafeEdge - priceRightEdge - 4).clamp(54, contentWidth);
    final destMaxChars = (destAvailPx ~/ 9).clamp(6, 18);
    final destShort = _clipTspl(_sanitizeTspl(label.destination), destMaxChars);
    // Reserve 9 dots/char + 4 dots safety buffer so right edge never touches BOX
    final destEstPx = destShort.length * 9 + 4;
    final destX = (rightSafeEdge - destEstPx)
        .clamp(priceRightEdge, rightSafeEdge - 14);
    sb.write('TEXT $destX,${footerPriceY + 4},"1",0,1,1,"$destShort"\r\n');

    final footerLeft = _formatShortDateTime(label.timestamp);
    final store = _sanitizeTspl(label.businessName);
    final footerText = store.isNotEmpty
        ? _clipTspl('$footerLeft - $store', font1MaxChars)
        : _clipTspl(footerLeft, font1MaxChars);
    sb.write('TEXT $leftInset,$footerTimeY,"1",0,1,1,"$footerText"\r\n');

    sb.write('PRINT 1,1\r\n');
  }

  for (final label in labels) {
    // Wrap all modifiers fully without dropping or truncating any details.
    final allModLines = <String>[];
    for (final rawLine in label.customizationLines) {
      allModLines.addAll(
        _wrapText(_sanitizeTspl(rawLine), font1MaxChars, maxLines: 6),
      );
    }

    // Compute modifier capacity on Page 1 ("Product Name")
    final p1NameLines = _wrapText(
      _sanitizeTspl(label.productName),
      font3MaxChars,
      maxLines: 2,
    );
    final p1ModStartY = 44 + (p1NameLines.length * 27) + 4 + 7;
    final p1AvailH = footerDividerY - 2 - p1ModStartY;
    final p1Cap = p1AvailH >= 14 ? (p1AvailH ~/ 16).clamp(1, 20) : 0;

    if (allModLines.isEmpty || allModLines.length <= p1Cap) {
      writeLabelFrame(
        label: label,
        heading: label.productName,
        modChunk: allModLines,
      );
      continue;
    }

    // Page 1 gets the first slice that cleanly fits above the footer.
    writeLabelFrame(
      label: label,
      heading: label.productName,
      modChunk: p1Cap > 0 ? allModLines.sublist(0, p1Cap) : const [],
    );

    // Continuation pages display "CONT - <Product Name>" and remaining modifiers.
    var offset = p1Cap;
    final contHeading = 'CONT - ${label.productName}';
    final contNameLines = _wrapText(
      _sanitizeTspl(contHeading),
      font3MaxChars,
      maxLines: 2,
    );
    final contModStartY = 44 + (contNameLines.length * 27) + 4 + 7;
    final contAvailH = footerDividerY - 2 - contModStartY;
    final contCap = contAvailH >= 14 ? (contAvailH ~/ 16).clamp(1, 20) : 1;

    while (offset < allModLines.length) {
      final end = (offset + contCap).clamp(offset, allModLines.length);
      writeLabelFrame(
        label: label,
        heading: contHeading,
        modChunk: allModLines.sublist(offset, end),
      );
      offset = end;
    }
  }

  return Uint8List.fromList(utf8.encode(sb.toString()));
}

/// One individual product barcode sticker printed via the Barcode Label flow.
class BarcodeStickerLabel {
  final String productName;
  final String sku;
  final double? price;

  const BarcodeStickerLabel({
    required this.productName,
    required this.sku,
    this.price,
  });

  bool get isPrintable => canEncodeCode39(sku);
  String get encodedSku => sku.trim().toUpperCase();
}

int _code39WidthDots(int dataLength, int narrow, int wide) {
  final totalChars = dataLength + 2; // start '*' + data + stop '*'
  return totalChars * (6 * narrow + 3 * wide) + (dataLength + 1) * narrow;
}

({int narrow, int wide}) _chooseCode39Geometry(int skuLength, int maxWidthDots) {
  const candidates = [
    (narrow: 2, wide: 4),
    (narrow: 2, wide: 3),
    (narrow: 1, wide: 3),
    (narrow: 1, wide: 2),
  ];
  for (final pair in candidates) {
    if (_code39WidthDots(skuLength, pair.narrow, pair.wide) <= maxWidthDots) {
      return pair;
    }
  }
  return (narrow: 1, wide: 2);
}

/// Builds TSPL2 barcode sticker commands sized to [widthMm] × [heightMm]
/// (one `CLS ... BARCODE ... PRINT 1,1` sticker block per item in [stickers]).
///
/// Content strictly includes only:
/// 1. Product Name centered at the top
/// 2. Horizontally centered Code 39 Barcode (with `human_readable = 0`, no SKU text)
/// 3. Centered Product Price below the barcode (only when [showProductPrice] is true)
Uint8List buildBarcodeStickersTsplBuffer(
  List<BarcodeStickerLabel> stickers, {
  int widthMm = 40,
  int heightMm = 30,
  bool showProductPrice = false,
}) {
  final printable = stickers.where((s) => s.isPrintable).toList();
  if (printable.isEmpty) return Uint8List(0);

  final effectiveW = widthMm > 0 ? widthMm : 40;
  final effectiveH = heightMm > 0 ? heightMm : 30;
  final wDots = effectiveW * labelDotsPerMm;
  final hDots = effectiveH * labelDotsPerMm;
  const int leftInset = 14;
  final int rightSafeEdge = (wDots - 20).clamp(leftInset + 80, wDots - 14);
  final font2MaxChars = ((rightSafeEdge - leftInset) ~/ 12).clamp(12, 36);
  final maxNameLines = effectiveH >= 30 ? 2 : 1;

  final sb = StringBuffer()
    ..write('SIZE $effectiveW mm,$effectiveH mm\r\n')
    ..write('GAP 2 mm,0 mm\r\n')
    ..write('DIRECTION 1\r\n')
    ..write('REFERENCE 0,0\r\n')
    ..write('SET TEAR ON\r\n');

  for (final sticker in printable) {
    sb.write('CLS\r\n');
    sb.write('BOX 6,6,${wDots - 6},${hDots - 6},2\r\n');

    final hasPrice =
        showProductPrice && sticker.price != null && sticker.price! > 0;

    // 1. Product Name centered at the top (no modifiers, no SKU)
    final nameLines = _wrapText(
      _sanitizeTspl(sticker.productName),
      font2MaxChars,
      maxLines: maxNameLines,
    );
    var cursorY = 14;
    for (final line in nameLines) {
      final linePx = line.length * 12;
      final nameX =
          ((wDots - linePx) ~/ 2).clamp(leftInset, rightSafeEdge - 12);
      sb.write('TEXT $nameX,$cursorY,"2",0,1,1,"$line"\r\n');
      cursorY += 22;
    }

    // Reserve bottom slot for price when Show Product Price is ON.
    final int priceReserveH = hasPrice ? 30 : 0;
    final int barAreaTop = cursorY + 8;
    final int barAreaBottom = hDots - 14 - priceReserveH;
    final int availBarH = (barAreaBottom - barAreaTop).clamp(44, 108);
    final int barHeight = availBarH.clamp(44, 88);
    final int barY = barAreaTop + ((availBarH - barHeight) ~/ 2);

    // 2. Barcode horizontally centered below product name, SKU text hidden (0)
    final sku = _sanitizeTspl(sticker.encodedSku);
    final usableWidthDots = (wDots - 36).clamp(120, wDots);
    final geom = _chooseCode39Geometry(sku.length, usableWidthDots);
    final symWidth = _code39WidthDots(sku.length, geom.narrow, geom.wide);
    final barX = ((wDots - symWidth) ~/ 2).clamp(14, (wDots - 28).clamp(14, wDots));

    sb.write(
      'BARCODE $barX,$barY,"39",$barHeight,0,0,${geom.narrow},${geom.wide},"$sku"\r\n',
    );

    // 3. Product Price centered below the barcode only when Show Product Price is ON
    if (hasPrice) {
      final priceStr =
          _clipTspl(_sanitizeTspl(formatMoney(sticker.price)), font2MaxChars);
      final pricePx = priceStr.length * 12;
      final priceX =
          ((wDots - pricePx) ~/ 2).clamp(leftInset, rightSafeEdge - 12);
      final priceY = (barY + barHeight + 8).clamp(barY + barHeight + 4, hDots - 30);
      sb.write('TEXT $priceX,$priceY,"2",0,1,1,"$priceStr"\r\n');
    }

    sb.write('PRINT 1,1\r\n');
  }

  return Uint8List.fromList(utf8.encode(sb.toString()));
}

/// Builds ESC/POS sticker blocks formatted to ~30 × 50 mm (20 chars wide),
/// cutting/separating after every individual product label.
Uint8List buildProductLabelsEscPosBuffer(List<ProductLabelItem> labels) {
  if (labels.isEmpty) return Uint8List(0);

  final chunks = <Uint8List>[
    Uint8List.fromList([_esc, 0x40]), // ESC @ Init
    Uint8List.fromList([_gs, 0x4c, 0x00, 0x00]), // GS L 0 0
  ];

  final borderTop = '+${'-' * (labelEscPosColumns - 2)}+\n';
  final divider = '${'-' * labelEscPosColumns}\n';
  final alignLeft = Uint8List.fromList([_esc, 0x61, 0x00]);
  final alignCenter = Uint8List.fromList([_esc, 0x61, 0x01]);
  final boldOn = Uint8List.fromList([_esc, 0x45, 0x01]);
  final boldOff = Uint8List.fromList([_esc, 0x45, 0x00]);
  final doubleHeightOn = Uint8List.fromList([_gs, 0x21, 0x01]);
  final normalSize = Uint8List.fromList([_gs, 0x21, 0x00]);
  final cut = Uint8List.fromList([_gs, 0x56, 0x41, 0x03]);
  const int maxModsPerPage = 4;

  void writeEscPosPage(
    ProductLabelItem label,
    String heading,
    List<String> modSlice,
  ) {
    final header = _padColumns(
      _clipTspl(_sanitizeEscPos('#${label.orderNumber}'), 13),
      label.unitCounterTag,
      labelEscPosColumns,
    );
    final dest = _clipTspl(_sanitizeEscPos(label.destination), labelEscPosColumns);
    final nameLines = _wrapText(
      _sanitizeEscPos(heading),
      labelEscPosColumns,
      maxLines: 3,
    );

    chunks.add(alignLeft);
    chunks.add(_ascii(borderTop));
    chunks.add(boldOn);
    chunks.add(_ascii('$header\n'));
    chunks.add(boldOff);
    chunks.add(_ascii('$dest\n'));
    chunks.add(_ascii(divider));

    chunks.add(alignCenter);
    chunks.add(boldOn);
    chunks.add(doubleHeightOn);
    for (final line in nameLines) {
      chunks.add(_ascii('$line\n'));
    }
    chunks.add(normalSize);
    chunks.add(boldOff);
    chunks.add(alignLeft);

    for (final line in modSlice) {
      chunks.add(_ascii('$line\n'));
    }

    chunks.add(_ascii(divider));
    final priceRow = _padColumns(
      _sanitizeEscPos(formatMoney(label.unitPrice)),
      label.totalUnits > 1 ? '(${label.unitIndex}/${label.totalUnits})' : 'QTY 1',
      labelEscPosColumns,
    );
    chunks.add(boldOn);
    chunks.add(_ascii('$priceRow\n'));
    chunks.add(boldOff);

    final timeRow =
        _clipTspl(_formatShortDateTime(label.timestamp), labelEscPosColumns);
    chunks.add(_ascii('$timeRow\n'));
    chunks.add(_ascii(borderTop));
    chunks.add(_ascii('\n\n'));
    chunks.add(cut);
  }

  for (final label in labels) {
    final wrappedMods = <String>[];
    for (final raw in label.customizationLines) {
      wrappedMods.addAll(
        _wrapText(_sanitizeEscPos(raw), labelEscPosColumns, maxLines: 6),
      );
    }

    if (wrappedMods.length <= maxModsPerPage) {
      writeEscPosPage(label, label.productName, wrappedMods);
    } else {
      writeEscPosPage(
        label,
        label.productName,
        wrappedMods.sublist(0, maxModsPerPage),
      );
      var offset = maxModsPerPage;
      final contHeading = 'CONT - ${label.productName}';
      while (offset < wrappedMods.length) {
        final end =
            (offset + maxModsPerPage).clamp(offset, wrappedMods.length);
        writeEscPosPage(
          label,
          contHeading,
          wrappedMods.sublist(offset, end),
        );
        offset = end;
      }
    }
  }

  return _concat(chunks);
}

({String cleanName, double price}) _parseModifierNameAndPrice(
  String rawText,
  double explicitPrice,
) {
  var text = rawText.trim();
  var price = explicitPrice > 0 ? explicitPrice : 0.0;
  final pricePattern = RegExp(
    r'\s*\(\s*\+\s*(?:₹|Rs\.?\s*|\$)?\s*(\d+(?:\.\d+)?)\s*\)\s*$',
    caseSensitive: false,
  );
  final match = pricePattern.firstMatch(text);
  if (match != null) {
    final parsed = double.tryParse(match.group(1) ?? '');
    if (price <= 0 && parsed != null && parsed > 0) {
      price = parsed;
    }
    text = text.substring(0, match.start).trim();
  }
  return (cleanName: text, price: price);
}

String _formatLabelModifierLine(
  String rawName,
  double explicitPrice, {
  required bool showModifierPrice,
  String indent = '',
}) {
  final parsed = _parseModifierNameAndPrice(rawName, explicitPrice);
  if (parsed.cleanName.isEmpty) return '';
  if (showModifierPrice && parsed.price > 0) {
    return '$indent+ ${parsed.cleanName} (+${formatMoney(parsed.price)})';
  }
  return '$indent+ ${parsed.cleanName}';
}

List<String> _collectCustomizationLines(
  ReceiptItem item, {
  bool showModifierPrice = false,
}) {
  final out = <String>[];
  for (final combo in item.comboItems) {
    final cname = combo.name.trim();
    if (cname.isNotEmpty) out.add('> $cname');
    for (final mod in combo.modifiers) {
      final line = _formatLabelModifierLine(
        mod.name,
        mod.price,
        showModifierPrice: showModifierPrice,
        indent: '  ',
      );
      if (line.isNotEmpty) out.add(line);
    }
  }
  for (final mod in item.selectedModifiers) {
    final line = _formatLabelModifierLine(
      mod.name,
      mod.price,
      showModifierPrice: showModifierPrice,
    );
    if (line.isNotEmpty) out.add(line);
  }
  if (out.isEmpty && item.rawSubLines.isNotEmpty) {
    for (final raw in item.rawSubLines) {
      final t = raw.trim();
      if (t.isEmpty) continue;
      if (t.startsWith('>')) {
        out.add(t);
      } else {
        final cleaned = (t.startsWith('•') || t.startsWith('*'))
            ? t.substring(1).trim()
            : t;
        final indent = raw.startsWith('  ') ? '  ' : '';
        final formatted = _formatLabelModifierLine(
          cleaned,
          0.0,
          showModifierPrice: showModifierPrice,
          indent: indent,
        );
        if (formatted.isNotEmpty) out.add(formatted);
      }
    }
  }
  return out;
}

String _resolveDestination(ReceiptOrder order) {
  if (order.orderType == 'DineIn') {
    final tbl = (order.tableName ?? '').trim();
    if (tbl.isNotEmpty) return tbl;
    return 'Dine-In';
  }
  final cust = (order.customerName ?? '').trim();
  if (cust.isNotEmpty) return cust;
  if (order.orderType == 'SmartOrdering') return 'Online Order';
  return 'Quick Sale';
}

String _formatShortDateTime(DateTime dt) {
  final d = dt.day.toString().padLeft(2, '0');
  final m = dt.month.toString().padLeft(2, '0');
  final h = dt.hour.toString().padLeft(2, '0');
  final min = dt.minute.toString().padLeft(2, '0');
  return '$d/$m $h:$min';
}

String _sanitizeTspl(String input) {
  final cleaned = _sanitizeEscPos(input).replaceAll('"', "'");
  final out = StringBuffer();
  for (final code in cleaned.codeUnits) {
    if (code >= 0x20 && code <= 0x7E) {
      out.writeCharCode(code);
    } else if (code == 0x20B9) {
      out.write('Rs ');
    }
  }
  return out.toString().trim();
}

String _sanitizeEscPos(String input) {
  return input
      .replaceAll('₹', 'Rs ')
      .replaceAll('•', '-')
      .replaceAll('—', '-')
      .replaceAll('–', '-')
      .replaceAll('\r', ' ')
      .replaceAll('\n', ' ')
      .trim();
}

String _clipTspl(String s, int maxLen) {
  if (s.length <= maxLen) return s;
  if (maxLen <= 2) return s.substring(0, maxLen);
  return '${s.substring(0, maxLen - 2)}..';
}

List<String> _wrapText(String text, int maxChars, {int maxLines = 3}) {
  final clean = text.trim();
  if (clean.isEmpty) return ['Item'];
  if (clean.length <= maxChars) return [clean];

  final lines = <String>[];
  final words = clean.split(RegExp(r'\s+'));
  var current = '';

  for (final w in words) {
    if (w.isEmpty) continue;
    final candidate = current.isEmpty ? w : '$current $w';
    if (candidate.length <= maxChars) {
      current = candidate;
      continue;
    }

    if (current.isNotEmpty) {
      lines.add(current);
      current = '';
      if (lines.length >= maxLines) break;
    }

    if (w.length > maxChars) {
      var offset = 0;
      while (offset < w.length && lines.length < maxLines) {
        final end = (offset + maxChars < w.length) ? offset + maxChars : w.length;
        final chunk = w.substring(offset, end);
        if (end < w.length) {
          lines.add(chunk);
        } else {
          current = chunk;
        }
        offset = end;
      }
      if (lines.length >= maxLines) break;
    } else {
      current = w;
    }
  }

  if (current.isNotEmpty && lines.length < maxLines) {
    lines.add(current);
  }

  if (lines.length == maxLines && words.join(' ').length > lines.join(' ').length) {
    lines[maxLines - 1] = _clipTspl(lines[maxLines - 1], maxChars);
  }
  return lines;
}

String _padColumns(String left, String right, int width) {
  final gap = (width - left.length - right.length).clamp(1, width);
  return '$left${' ' * gap}$right';
}

Uint8List _ascii(String s) => Uint8List.fromList(utf8.encode(s));

Uint8List _concat(List<Uint8List> parts) {
  var total = 0;
  for (final p in parts) {
    total += p.length;
  }
  final out = Uint8List(total);
  var offset = 0;
  for (final p in parts) {
    out.setRange(offset, offset + p.length, p);
    offset += p.length;
  }
  return out;
}
