// Minimal ESC/POS command builder — enough to print a receipt to any
// standard thermal printer listening on a raw TCP port (typically 9100).
//
// Direct Dart port of `electron/printing/escpos.js`. Every command byte,
// column width, label and ordering is kept identical so the paper output
// matches the JavaScript implementation exactly.
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

// ignore: depend_on_referenced_packages
import 'package:qr/qr.dart';

import '../models/receipt_model.dart';
import '../models/tax_model.dart';
import '../utils/refund_calculator.dart';
import 'unicode_rasterizer.dart';

class PaperSize {
  PaperSize._();
  static const String mm58 = 'mm58';
  static const String mm80 = 'mm80';
}

const Map<String, int> charsPerLine = {
  // Both 58mm (384 dots / 12 = 32 cols) and 80mm (576 dots / 12 = 48 cols) use
  // standard Font A so headers, separators, body rows, and Tamil rasters fill
  // 100% of the paper width edge-to-edge with zero blank margins.
  PaperSize.mm58: 32,
  PaperSize.mm80: 48,
};

const int _esc = 0x1b;
const int _gs = 0x1d;

final Uint8List _init = Uint8List.fromList([_esc, 0x40]);
final Uint8List _setLeftMarginZero = Uint8List.fromList([_gs, 0x4c, 0x00, 0x00]);
final Uint8List _alignCenter = Uint8List.fromList([_esc, 0x61, 0x01]);
final Uint8List _alignLeft = Uint8List.fromList([_esc, 0x61, 0x00]);
final Uint8List _boldOn = Uint8List.fromList([_esc, 0x45, 0x01]);
final Uint8List _boldOff = Uint8List.fromList([_esc, 0x45, 0x00]);
final Uint8List _cut = Uint8List.fromList([_gs, 0x56, 0x41, 0x03]);
final Uint8List _feed = _bytes('\n\n\n');

/// `GS !` character-size selector. The kitchen ticket is read across a hot
/// pass at arm's length, so its dish lines print double-width and -height.
final Uint8List _sizeDouble = Uint8List.fromList([_gs, 0x21, 0x11]);

/// `GS ! 0x01` — double-height only (single width) for 58mm headings and
/// Kitchen/Void dish lines so narrow rolls do not print oversized text.
final Uint8List _sizeDoubleHeight = Uint8List.fromList([_gs, 0x21, 0x01]);
final Uint8List _sizeNormal = Uint8List.fromList([_gs, 0x21, 0x00]);

Uint8List _headingSizeFor(String paperSize) =>
    paperSize == PaperSize.mm58 ? _sizeDoubleHeight : _sizeDouble;

/// `Buffer.from(str)` — Node defaults to UTF-8, so does this.
Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

/// Mirrors JS `formatMoney`: `'Rs ' + Number(amount || 0).toFixed(2)`.
String formatMoney(num? amount) {
  final value = (amount == null || amount == 0) ? 0.0 : amount.toDouble();
  return 'Rs ${value.toStringAsFixed(2)}';
}

final RegExp _trailingParenModifierPricePattern = RegExp(
  r'\s*\(\s*(?:\+\s*(?:₹|Rs\.?\s*|\$)?|(?:₹|Rs\.?\s*|\$))\s*(\d+(?:,\d{3})*(?:\.\d+)?)\s*\)\s*$',
  caseSensitive: false,
);

final RegExp _trailingLooseModifierPricePattern = RegExp(
  r'\s*(?:[-–—:]\s*|\+\s*)?(?:₹|\bRs\.?\s*)\s*(\d+(?:,\d{3})*(?:\.\d+)?)\s*$',
  caseSensitive: false,
);

({String cleanName, double price}) _parseReceiptModifierLabel(
  String rawText,
  double explicitPrice,
) {
  var text = rawText.trim();
  var price = explicitPrice > 0 ? explicitPrice : 0.0;

  final parenMatch = _trailingParenModifierPricePattern.firstMatch(text);
  if (parenMatch != null) {
    final parsed =
        double.tryParse((parenMatch.group(1) ?? '').replaceAll(',', ''));
    if (price <= 0 && parsed != null && parsed > 0) {
      price = parsed;
    }
    text = text.substring(0, parenMatch.start).trim();
  } else {
    final looseMatch = _trailingLooseModifierPricePattern.firstMatch(text);
    if (looseMatch != null) {
      final parsed =
          double.tryParse((looseMatch.group(1) ?? '').replaceAll(',', ''));
      if (price <= 0 && parsed != null && parsed > 0) {
        price = parsed;
      }
      text = text.substring(0, looseMatch.start).trim();
    }
  }

  return (cleanName: text, price: price);
}

/// Formats a modifier sub-line for customer Order Receipts using `Rs` instead
/// of `₹` for any modifier amount.
String formatOrderReceiptModifierLabel(ReceiptSubItem mod) {
  final parsed = _parseReceiptModifierLabel(mod.name, mod.price);
  final base = parsed.cleanName.replaceAll('₹', 'Rs ').trim();
  if (parsed.price > 0) {
    final priceText = '(+${formatMoney(parsed.price)})';
    return base.isEmpty ? priceText : '$base $priceText';
  }
  return base.isEmpty ? mod.name.replaceAll('₹', 'Rs ').trim() : base;
}

/// Formats a modifier sub-line for Kitchen / Void Tickets with only the
/// modifier name (and any quantity tag), omitting all prices.
String formatKitchenReceiptModifierLabel(ReceiptSubItem mod) {
  var text = _parseReceiptModifierLabel(mod.name, mod.price).cleanName;
  text = text.replaceFirst(_trailingLooseModifierPricePattern, '').trim();
  return text;
}

ReceiptItem _normalizePrintableItem(ReceiptItem item) {
  if (!item.name.contains('\n') ||
      item.comboItems.isNotEmpty ||
      item.selectedModifiers.isNotEmpty) {
    return item;
  }
  final unitPrice = item.quantity > 0 ? (item.lineTotal / item.quantity) : 0.0;
  final parsed = ReceiptItem.fromOrderItem({
    'id': item.cartItemId,
    'product_id': item.productId,
    'category_id': item.categoryId,
    'label_printer_enabled': item.labelPrinterEnabled,
    'product_name': item.name,
    'quantity': item.quantity,
    'price': unitPrice,
    'line_total': item.lineTotal,
    'refunded_quantity': item.refundedQuantity,
  }, item.cartItemId);
  return parsed.copyWith(
    quantity: item.quantity,
    lineTotal: item.lineTotal,
    refundedQuantity: item.refundedQuantity,
    isRefunded: item.isRefunded,
    notes: item.notes,
  );
}

List<String> _wrapThermalNoteLines(
  String note, {
  required String firstPrefix,
  required String contPrefix,
  required int width,
}) {
  final clean = note.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  if (clean.isEmpty) return const [];
  final maxFirst = (width - firstPrefix.length).clamp(10, width);
  final maxCont = (width - contPrefix.length).clamp(10, width);
  final out = <String>[];

  for (final paragraph in clean.split('\n')) {
    final words = paragraph.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) continue;
    var current = '';
    var isFirstLine = out.isEmpty;
    for (final word in words) {
      final limit = isFirstLine ? maxFirst : maxCont;
      if (current.isEmpty) {
        current = word;
      } else if (current.length + 1 + word.length <= limit) {
        current = '$current $word';
      } else {
        out.add('${isFirstLine ? firstPrefix : contPrefix}$current');
        isFirstLine = false;
        current = word;
      }
    }
    if (current.isNotEmpty) {
      out.add('${isFirstLine ? firstPrefix : contPrefix}$current');
    }
  }
  return out;
}

Future<void> _appendTextOrRasterLine(
  List<Uint8List> parts,
  String text, {
  required String paperSize,
  bool bold = false,
  bool doubleSize = false,
  bool center = false,
  double leftIndentPx = 0.0,
}) async {
  if (!needsUnicodeRaster(text)) {
    parts.add(_bytes('$text\n'));
    return;
  }
  final raster = await rasterizeTextLineToEscPos(
    text.trimLeft(),
    paperSize: paperSize,
    bold: bold,
    doubleSize: doubleSize,
    center: center,
    leftIndentPx: leftIndentPx,
  );
  if (raster.isNotEmpty) {
    parts.add(raster);
  } else {
    parts.add(_bytes('$text\n'));
  }
}

Future<void> _appendPadOrRasterLine(
  List<Uint8List> parts,
  String left,
  String right,
  int width, {
  required String paperSize,
  bool bold = false,
  bool doubleSize = false,
}) async {
  if (!needsUnicodeRaster(left) && !needsUnicodeRaster(right)) {
    parts.add(_bytes('${padLine(left, right, width)}\n'));
    return;
  }
  final raster = await rasterizePadLineToEscPos(
    left,
    right,
    paperSize: paperSize,
    bold: bold,
    doubleSize: doubleSize,
  );
  if (raster.isNotEmpty) {
    parts.add(raster);
  } else {
    parts.add(_bytes('${padLine(left, right, width)}\n'));
  }
}

Future<void> _appendItemRowOrRaster(
  List<Uint8List> parts, {
  required String qty,
  required String name,
  required String price,
  required int width,
  required String paperSize,
  String? extraLineBelowName,
}) async {
  if (!needsUnicodeRaster(qty) &&
      !needsUnicodeRaster(name) &&
      !needsUnicodeRaster(price) &&
      (extraLineBelowName == null || !needsUnicodeRaster(extraLineBelowName))) {
    parts.add(_bytes('${itemRow(qty, name, price, width)}\n'));
    if (extraLineBelowName != null && extraLineBelowName.isNotEmpty) {
      parts.add(_bytes('${' ' * 5}$extraLineBelowName\n'));
    }
    return;
  }
  final raster = await rasterizeItemRowToEscPos(
    qty: qty,
    name: name,
    price: price,
    paperSize: paperSize,
    extraLineBelowName: extraLineBelowName,
  );
  if (raster.isNotEmpty) {
    parts.add(raster);
  } else {
    parts.add(_bytes('${itemRow(qty, name, price, width)}\n'));
    if (extraLineBelowName != null && extraLineBelowName.isNotEmpty) {
      parts.add(_bytes('${' ' * 5}$extraLineBelowName\n'));
    }
  }
}

Future<void> _appendKitchenDishLinesAsync(
  List<Uint8List> parts,
  ReceiptItem rawItem, {
  int width = 48,
  String paperSize = PaperSize.mm80,
}) async {
  final item = _normalizePrintableItem(rawItem);
  final headline = '${item.quantity} x ${item.name}';
  if (needsUnicodeRaster(headline)) {
    final raster = await rasterizeTextLineToEscPos(
      headline,
      paperSize: paperSize,
      bold: false,
      doubleSize: true,
    );
    if (raster.isNotEmpty) {
      parts.add(raster);
    } else {
      parts.addAll([
        _headingSizeFor(paperSize),
        _boldOn,
        _bytes('$headline\n'),
        _boldOff,
        _sizeNormal,
      ]);
    }
  } else {
    parts.addAll([
      _headingSizeFor(paperSize),
      _boldOn,
      _bytes('$headline\n'),
      _boldOff,
      _sizeNormal,
    ]);
  }
  final indent1 = paperSize == PaperSize.mm58 ? 36.0 : 48.0;
  final indent2 = paperSize == PaperSize.mm58 ? 54.0 : 72.0;
  for (final combo in item.comboItems) {
    await _appendTextOrRasterLine(
      parts,
      '    > ${combo.name}',
      paperSize: paperSize,
      leftIndentPx: indent1,
    );
    for (final mod in combo.modifiers) {
      final modText = formatKitchenReceiptModifierLabel(mod);
      if (modText.isNotEmpty) {
        await _appendTextOrRasterLine(
          parts,
          '      * $modText',
          paperSize: paperSize,
          leftIndentPx: indent2,
        );
      }
    }
  }
  for (final mod in item.selectedModifiers) {
    final modText = formatKitchenReceiptModifierLabel(mod);
    if (modText.isNotEmpty) {
      await _appendTextOrRasterLine(
        parts,
        '    * $modText',
        paperSize: paperSize,
        leftIndentPx: indent1,
      );
    }
  }
  if (item.hasNotes) {
    final noteRaw = item.notes!.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    if (needsUnicodeRaster(noteRaw)) {
      await _appendTextOrRasterLine(
        parts,
        '[*] NOTE: $noteRaw',
        paperSize: paperSize,
        bold: true,
        leftIndentPx: indent1,
      );
    } else {
      final noteLines = _wrapThermalNoteLines(
        item.notes!,
        firstPrefix: '    [*] NOTE: ',
        contPrefix: '        ',
        width: width,
      );
      if (noteLines.isNotEmpty) {
        parts.add(_boldOn);
        for (final nl in noteLines) {
          parts.add(_bytes('$nl\n'));
        }
        parts.add(_boldOff);
      }
    }
  }
  parts.add(_bytes('\n'));
}

/// JS `String.prototype.substring(0, n)` never throws — it clamps.
String _clip(String s, int n) => s.length <= n ? s : s.substring(0, n);

/// Pad left and right strings to fill exactly [width] chars.
String padLine(String left, String right, int width) {
  final space = (width - left.length - right.length) < 1
      ? 1
      : (width - left.length - right.length);
  return left + ' ' * space + right;
}

/// Format a 3-column item row:
/// qty (5 chars) | name (fills) | price (right-aligned).
String itemRow(String qty, String name, String price, int width) {
  final priceWidth = (width * 0.25).floor() < 12 ? (width * 0.25).floor() : 12;
  const qtyWidth = 5;
  final nameWidth = width - qtyWidth - priceWidth - 1; // 1 space before price
  final qtyStr = _clip(qty.padRight(qtyWidth), qtyWidth);
  final nameStr = _clip(name, nameWidth).padRight(nameWidth);
  final priceStr = price.padLeft(priceWidth);
  return '$qtyStr$nameStr $priceStr';
}

/// Rasterises any image into a `GS v 0` bit-image command.
///
/// Divisible by 8 in width, thresholded to 1-bit monochrome using luminance/alpha.
Future<Uint8List> convertImageToEscPos(
  Uint8List? imageBytes, {
  int targetWidth = 160,
  int targetHeight = 160,
}) async {
  if (imageBytes == null || imageBytes.isEmpty) return Uint8List(0);

  try {
    final buffer = await ui.ImmutableBuffer.fromUint8List(imageBytes);
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    final codec = await descriptor.instantiateCodec(
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );
    final frame = await codec.getNextFrame();
    final image = frame.image;

    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    codec.dispose();
    descriptor.dispose();
    if (byteData == null) return Uint8List(0);

    final bitmap = byteData.buffer.asUint8List();

    final width = targetWidth;
    final height = targetHeight;

    final widthBytes = (width / 8).ceil();
    final xL = widthBytes % 256;
    final xH = (widthBytes / 256).floor();
    final yL = height % 256;
    final yH = (height / 256).floor();

    final header =
        Uint8List.fromList([_gs, 0x76, 0x30, 0x00, xL, xH, yL, yH]);
    final data = Uint8List(widthBytes * height);

    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final offset = (y * width + x) * 4;
        final r = bitmap[offset];
        final g = bitmap[offset + 1];
        final b = bitmap[offset + 2];
        final a = bitmap[offset + 3];

        var isBlack = false;
        if (a > 50) {
          final luminance = 0.299 * r + 0.587 * g + 0.114 * b;
          if (luminance < 128) {
            isBlack = true;
          }
        }

        if (isBlack) {
          final byteIdx = y * widthBytes + (x / 8).floor();
          final bitIdx = 7 - (x % 8);
          data[byteIdx] |= (1 << bitIdx);
        }
      }
    }

    return _concat([header, data, _bytes('\n')]);
  } catch (err) {
    // ignore: avoid_print
    print('Failed to convert image to ESC/POS: $err');
    return Uint8List(0);
  }
}

/// Rasterises the store logo into a `GS v 0` bit-image command.
Future<Uint8List> convertLogoToEscPos(Uint8List? logoBytes) {
  return convertImageToEscPos(logoBytes, targetWidth: 160, targetHeight: 160);
}

/// Generates ESC/POS standard QR code command bytes (GS ( k).
Uint8List generateEscPosQrCode(String text, {int moduleSize = 8}) {
  final textBytes = utf8.encode(text);
  final len = textBytes.length + 3;
  final pL = len % 256;
  final pH = (len / 256).floor();

  final bytes = <int>[];
  // 1. Select Model: Model 2 (standard)
  bytes.addAll([_gs, 0x28, 0x6b, 0x04, 0x00, 0x31, 0x41, 0x32, 0x00]);
  // 2. Set Module Size: moduleSize (1 to 16)
  bytes.addAll([_gs, 0x28, 0x6b, 0x03, 0x00, 0x31, 0x43, moduleSize.clamp(1, 16)]);
  // 3. Set Error Correction Level: Level M (49 = '1')
  bytes.addAll([_gs, 0x28, 0x6b, 0x03, 0x00, 0x31, 0x45, 0x31]);
  // 4. Store Data in Symbol Storage Area
  bytes.addAll([_gs, 0x28, 0x6b, pL, pH, 0x31, 0x50, 0x30]);
  bytes.addAll(textBytes);
  // 5. Print Symbol
  bytes.addAll([_gs, 0x28, 0x6b, 0x03, 0x00, 0x31, 0x51, 0x30]);

  return Uint8List.fromList(bytes);
}

/// Rasterizes [qrUrl] directly into a crisp 1-bit monochrome `GS v 0` ESC/POS
/// bit-image with a 4-module white quiet zone so it prints reliably on 58mm/80mm
/// USB, LAN, and inbuilt thermal printers (even models without native `GS ( k` QR).
Uint8List rasterizeQrToEscPos(
  String qrUrl, {
  String paperSize = PaperSize.mm80,
}) {
  final trimmed = qrUrl.trim();
  if (trimmed.isEmpty) return Uint8List(0);
  try {
    final qrCode = QrCode.fromData(
      data: trimmed,
      errorCorrectLevel: QrErrorCorrectLevel.M,
    );
    final qrImage = QrImage(qrCode);
    final moduleCount = qrImage.moduleCount;
    if (moduleCount <= 0) return Uint8List(0);

    const quietModules = 4;
    final totalModules = moduleCount + quietModules * 2;
    final maxDots = paperSize == PaperSize.mm58 ? 352 : 384;
    final pxPerMod = (maxDots ~/ totalModules).clamp(3, 10);
    final qrPixelSize = totalModules * pxPerMod;
    final widthBytes = (qrPixelSize + 7) ~/ 8;
    final padX = ((widthBytes * 8) - qrPixelSize) ~/ 2;
    final height = qrPixelSize;

    final header = Uint8List.fromList([
      _gs,
      0x76,
      0x30,
      0x00,
      widthBytes % 256,
      widthBytes ~/ 256,
      height % 256,
      height ~/ 256,
    ]);
    final data = Uint8List(widthBytes * height);

    for (var row = 0; row < moduleCount; row++) {
      final yStart = (row + quietModules) * pxPerMod;
      for (var col = 0; col < moduleCount; col++) {
        if (!qrImage.isDark(row, col)) continue;
        final xStart = padX + (col + quietModules) * pxPerMod;
        for (var dy = 0; dy < pxPerMod; dy++) {
          final rowOffset = (yStart + dy) * widthBytes;
          for (var dx = 0; dx < pxPerMod; dx++) {
            final x = xStart + dx;
            data[rowOffset + (x >> 3)] |= (1 << (7 - (x & 7)));
          }
        }
      }
    }

    return _concat([header, data, _bytes('\n')]);
  } catch (err) {
    // ignore: avoid_print
    print('Failed to rasterize QR to ESC/POS: $err');
    return Uint8List(0);
  }
}

/// Builds the raw ESC/POS byte stream for a Smart Ordering QR Playcard.
Future<Uint8List> buildQrPlacardBuffer({
  required String businessName,
  required String title,
  required String subtitle,
  required String qrUrl,
  Uint8List? qrImageBytes,
  String paperSize = PaperSize.mm80,
  String? placardType,
  String? instructionText,
}) async {
  final width = charsPerLine[paperSize] ?? charsPerLine[PaperSize.mm80]!;
  final sep = _bytes('${'-' * width}\n');
  final dSep = _bytes('${'=' * width}\n');

  final headingSize = _headingSizeFor(paperSize);
  final parts = <Uint8List>[
    _init,
    _setLeftMarginZero,
    _alignCenter,
  ];

  if (businessName.trim().isNotEmpty) {
    final bizLabel = businessName.trim().toUpperCase();
    if (needsUnicodeRaster(bizLabel)) {
      final raster = await rasterizeTextLineToEscPos(
        bizLabel,
        paperSize: paperSize,
        bold: true,
        doubleSize: true,
        center: true,
      );
      if (raster.isNotEmpty) {
        parts.addAll([raster, dSep]);
      } else {
        parts.addAll([headingSize, _boldOn, _bytes('$bizLabel\n'), _sizeNormal, _boldOff, dSep]);
      }
    } else {
      parts.addAll([
        headingSize,
        _boldOn,
        _bytes('$bizLabel\n'),
        _sizeNormal,
        _boldOff,
        dSep,
      ]);
    }
  }

  final typeStr = (placardType ?? 'SMART ORDERING QR').toUpperCase();
  final titleUpper = title.trim().toUpperCase();
  parts.addAll([
    _alignCenter,
    _boldOn,
    _bytes('$typeStr\n'),
    _boldOff,
  ]);
  if (needsUnicodeRaster(titleUpper)) {
    final raster = await rasterizeTextLineToEscPos(
      titleUpper,
      paperSize: paperSize,
      bold: true,
      doubleSize: true,
      center: true,
    );
    if (raster.isNotEmpty) {
      parts.add(raster);
    } else {
      parts.addAll([headingSize, _boldOn, _bytes('$titleUpper\n'), _sizeNormal, _boldOff]);
    }
  } else {
    parts.addAll([
      headingSize,
      _boldOn,
      _bytes('$titleUpper\n'),
      _sizeNormal,
      _boldOff,
    ]);
  }

  if (subtitle.trim().isNotEmpty) {
    await _appendTextOrRasterLine(
      parts,
      subtitle.trim(),
      paperSize: paperSize,
      center: true,
    );
  }

  parts.add(sep);

  // Rasterized QR Code image (always falls back to crisp 1-bit `GS v 0` QR raster
  // when no PNG bytes are supplied or image decoding fails, then native `GS ( k`).
  Uint8List qrBuffer = Uint8List(0);
  if (qrImageBytes != null && qrImageBytes.isNotEmpty) {
    final qrSize = paperSize == PaperSize.mm58 ? 240 : 288;
    qrBuffer = await convertImageToEscPos(
      qrImageBytes,
      targetWidth: qrSize,
      targetHeight: qrSize,
    );
  }
  if (qrBuffer.isEmpty && qrUrl.trim().isNotEmpty) {
    qrBuffer = rasterizeQrToEscPos(qrUrl, paperSize: paperSize);
  }
  if (qrBuffer.isNotEmpty) {
    parts.addAll([_alignCenter, qrBuffer]);
  } else if (qrUrl.trim().isNotEmpty) {
    final nativeQr = generateEscPosQrCode(
      qrUrl,
      moduleSize: paperSize == PaperSize.mm58 ? 6 : 8,
    );
    parts.addAll([_alignCenter, nativeQr, _bytes('\n')]);
  }

  final now = DateTime.now();
  final dateTimeStr = 'Printed: ${formatReceiptDate(now)} ${formatReceiptTime(now)}';

  final instruction = (instructionText != null && instructionText.trim().isNotEmpty)
      ? instructionText.trim()
      : 'Scan with phone camera to view menu & order';

  parts.addAll([
    sep,
    _alignCenter,
    _bytes('$instruction\n'),
    sep,
    _bytes('$dateTimeStr\n'),
    _boldOn,
    _bytes('Powered by IQ POS\n'),
    _boldOff,
    dSep,
    _feed,
    _cut,
  ]);

  return _concat(parts);
}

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

/// Two-digit zero padding used by the `en-GB` date/time formats below.
String _two(int v) => v.toString().padLeft(2, '0');

/// `new Date(...).toLocaleDateString('en-GB')` → `dd/mm/yyyy`.
String formatReceiptDate(DateTime dt) =>
    '${_two(dt.day)}/${_two(dt.month)}/${dt.year.toString().padLeft(4, '0')}';

/// `toLocaleTimeString('en-GB', { hour/minute/second: '2-digit', hour12: false })`
/// → `HH:mm:ss`.
String formatReceiptTime(DateTime dt) =>
    '${_two(dt.hour)}:${_two(dt.minute)}:${_two(dt.second)}';

/// Returns true when [receipt] is a regular Order Receipt (e.g. Dine-In or Quick Sale)
/// eligible for optional user and customer header lines.
bool isEligibleOrderReceipt(ReceiptData receipt) {
  if (receipt.document != PrintDocument.receipt) return false;
  final status = (receipt.order.status ?? '').trim().toUpperCase();
  if (status.startsWith('REFUND')) return false;
  return true;
}

/// Formats the centered user header line (e.g. `Santhosh` or `Santhosh (Admin)`)
/// when [ReceiptData.showUserNameOnReceipt] is enabled. Returns `null` when hidden.
String? formatReceiptUserLine(ReceiptData receipt) {
  if (!isEligibleOrderReceipt(receipt)) return null;
  if (receipt.showUserNameOnReceipt != true) return null;
  final name = (receipt.receiptUserName ?? '').trim();
  if (name.isEmpty) return null;
  final role = (receipt.receiptUserRole ?? '').trim();
  if (receipt.showUserRoleOnReceipt == true && role.isNotEmpty) {
    return '$name ($role)';
  }
  return name;
}

/// Formats left-aligned customer detail lines (`Customer: ...`, `Phone: ...`)
/// below user details when [ReceiptData.showCustomerDetailsOnReceipt] is enabled.
List<String> formatReceiptCustomerLines(ReceiptData receipt) {
  if (!isEligibleOrderReceipt(receipt)) return const [];
  if (receipt.showCustomerDetailsOnReceipt != true) return const [];
  final lines = <String>[];
  final custName = (receipt.order.customerName ?? '').trim();
  final custPhone = (receipt.order.customerPhone ?? '').trim();
  if (custName.isNotEmpty && !custName.startsWith('Reason:')) {
    lines.add('Customer: $custName');
  }
  if (custPhone.isNotEmpty) {
    lines.add('Phone: $custPhone');
  }
  return lines;
}

/// Builds the raw ESC/POS byte stream for one print job.
///
/// Dispatches on [ReceiptData.document] so every existing call site — USB, LAN,
/// test print — picks up kitchen tickets without needing its own branch.
///
/// Async only because the logo has to be decoded through `dart:ui`; the
/// resulting receipt bytes are identical to the synchronous JS builder.
Future<Uint8List> buildReceiptBuffer(ReceiptData receipt) async {
  if (receipt.document == PrintDocument.voidTicket) {
    return buildVoidTicketBuffer(receipt);
  }
  if (receipt.document == PrintDocument.kitchenTicket) {
    return buildKitchenTicketBuffer(receipt);
  }

  final width = charsPerLine[receipt.paperSize] ?? charsPerLine[PaperSize.mm80]!;
  final sep = _bytes('${'-' * width}\n');

  final order = receipt.order;
  final items = receipt.items;

  final dateObj = order.createdAt ?? DateTime.now();
  final formattedDate = formatReceiptDate(dateObj);
  final formattedTime = formatReceiptTime(dateObj);
  final dateTimeLine =
      '${padLine('Date: $formattedDate', 'Time: $formattedTime', width)}\n';

  final parts = <Uint8List>[
    _init,
    _setLeftMarginZero,
  ];

  if (receipt.logoBytes != null && receipt.logoBytes!.isNotEmpty) {
    final logoBuffer = await convertLogoToEscPos(receipt.logoBytes);
    if (logoBuffer.isNotEmpty) {
      parts.addAll([_alignCenter, logoBuffer]);
    }
  }

  // ── Store Name (centered, before address lines) ──
  final businessName =
      (receipt.businessName == null || receipt.businessName!.isEmpty)
          ? 'Store'
          : receipt.businessName!;
  if (needsUnicodeRaster(businessName)) {
    final raster = await rasterizeTextLineToEscPos(
      businessName,
      paperSize: receipt.paperSize,
      bold: true,
      center: true,
    );
    if (raster.isNotEmpty) {
      parts.add(raster);
    } else {
      parts.addAll([_alignCenter, _boldOn, _bytes('$businessName\n'), _boldOff]);
    }
  } else {
    parts.addAll([
      _alignCenter,
      _boldOn,
      _bytes('$businessName\n'),
      _boldOff,
    ]);
  }

  // ── Address / Phone lines (optional, centered) ──
  final addrFields = [
    receipt.addrLine1,
    receipt.addrLine2,
    receipt.addrLine3,
    receipt.addrLine4,
    receipt.phoneNumber,
  ].where((l) => l != null && l.isNotEmpty).cast<String>();
  for (final line in addrFields) {
    parts.add(_alignCenter);
    await _appendTextOrRasterLine(
      parts,
      line,
      paperSize: receipt.paperSize,
      center: true,
    );
  }

  parts.add(sep);

  final userLine = formatReceiptUserLine(receipt);
  if (userLine != null) {
    parts.add(_alignCenter);
    await _appendTextOrRasterLine(
      parts,
      userLine,
      paperSize: receipt.paperSize,
      center: true,
    );
  }
  for (final custLine in formatReceiptCustomerLines(receipt)) {
    parts.add(_alignLeft);
    await _appendTextOrRasterLine(
      parts,
      custLine,
      paperSize: receipt.paperSize,
    );
  }

  parts.addAll([
    // ── Date & Time ──
    _alignLeft,
    _bytes(dateTimeLine),
    sep,

    // ── Order Number ──
    _alignCenter,
    _bytes('${order.orderNumber ?? ''}\n'),
    sep,
  ]);

  // ── Dine-In Only: Pax Count (Left) & Table Number (Right) directly above Order Receipt title ──
  if (order.orderType == 'DineIn') {
    final tableLabel = (order.tableName?.trim() ?? '').isEmpty
        ? 'Table: -'
        : ((order.tableName?.trim() ?? '').toLowerCase().startsWith('table')
            ? (order.tableName?.trim() ?? '')
            : 'Table: ${order.tableName?.trim() ?? ''}');
    parts.add(_alignLeft);
    await _appendPadOrRasterLine(
      parts,
      'Pax: ${order.pax != null && order.pax! > 0 ? order.pax! : 1}',
      tableLabel,
      width,
      paperSize: receipt.paperSize,
    );
    parts.add(sep);
  } else if (order.orderType == 'Delivery') {
    parts.addAll([_alignCenter, _bytes('Food Delivery\n')]);
    if (order.deliveryAddress != null && order.deliveryAddress!.isNotEmpty) {
      await _appendTextOrRasterLine(
        parts,
        'Addr: ${order.deliveryAddress}',
        paperSize: receipt.paperSize,
        center: true,
      );
    }
    if (order.deliveryPartnerName != null && order.deliveryPartnerName!.isNotEmpty) {
      await _appendTextOrRasterLine(
        parts,
        'Partner: ${order.deliveryPartnerName}',
        paperSize: receipt.paperSize,
        center: true,
      );
    }
    parts.add(sep);
  } else if (order.orderType == 'QuickSale' || order.orderType == 'Quick Sale') {
    parts.addAll([_alignCenter, _bytes('Quick Sale\n'), sep]);
  }

  parts.addAll([
    // ── "Order Receipt" title ──
    _boldOn,
    _bytes('Order Receipt\n'),
    _boldOff,
    sep,

    // ── Item table header (switch to left-align for columnar data) ──
    _alignLeft,
    _boldOn,
    _bytes('${itemRow('Qty', 'Product Name', 'Price', width)}\n'),
    _boldOff,
    sep,
  ]);

  // ── Item rows ──
  final displayItems = ReceiptData.partitionItemsForDisplay(items);
  final priceWidth = (width * 0.25).floor() < 12 ? (width * 0.25).floor() : 12;
  const qtyWidth = 5;
  final nameWidth = width - qtyWidth - priceWidth - 1;

  final indent1 = receipt.paperSize == PaperSize.mm58 ? 18.0 : 22.0;
  final indent2 = receipt.paperSize == PaperSize.mm58 ? 36.0 : 45.0;

  for (final rawItem in displayItems) {
    final item = _normalizePrintableItem(rawItem);
    final qtyStr = '${item.quantity}x';
    final priceStr = formatMoney(item.lineTotal);
    if (item.isRefunded) {
      final labeledName = '${item.name} (Refunded)';
      if (!needsUnicodeRaster(item.name) && labeledName.length <= nameWidth) {
        parts.add(_bytes('${itemRow(qtyStr, labeledName, priceStr, width)}\n'));
      } else {
        await _appendItemRowOrRaster(
          parts,
          qty: qtyStr,
          name: item.name,
          price: priceStr,
          width: width,
          paperSize: receipt.paperSize,
          extraLineBelowName: '(Refunded)',
        );
      }
    } else {
      await _appendItemRowOrRaster(
        parts,
        qty: qtyStr,
        name: item.name,
        price: priceStr,
        width: width,
        paperSize: receipt.paperSize,
      );
    }
    for (final combo in item.comboItems) {
      await _appendTextOrRasterLine(
        parts,
        '  > ${combo.name}',
        paperSize: receipt.paperSize,
        leftIndentPx: indent1,
      );
      for (final mod in combo.modifiers) {
        final modText = formatOrderReceiptModifierLabel(mod);
        if (modText.isNotEmpty) {
          await _appendTextOrRasterLine(
            parts,
            '    * $modText',
            paperSize: receipt.paperSize,
            leftIndentPx: indent2,
          );
        }
      }
    }
    for (final mod in item.selectedModifiers) {
      final modText = formatOrderReceiptModifierLabel(mod);
      if (modText.isNotEmpty) {
        await _appendTextOrRasterLine(
          parts,
          '  > $modText',
          paperSize: receipt.paperSize,
          leftIndentPx: indent1,
        );
      }
    }
    if (item.hasNotes) {
      final noteRaw = item.notes!.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
      if (needsUnicodeRaster(noteRaw)) {
        await _appendTextOrRasterLine(
          parts,
          '[*] Note: $noteRaw',
          paperSize: receipt.paperSize,
          leftIndentPx: indent1,
        );
      } else {
        final noteLines = _wrapThermalNoteLines(
          item.notes!,
          firstPrefix: '  [*] Note: ',
          contPrefix: '      ',
          width: width,
        );
        for (final nl in noteLines) {
          parts.add(_bytes('$nl\n'));
        }
      }
    }
    if ((receipt.productWiseTaxPrint ?? false) && item.shouldShowProductTax) {
      parts.add(_bytes(
          '  Product Tax - ${formatMoney(item.productTaxAmount)}\n'));
    }
  }

  parts.add(sep);

  final taxVal = order.taxAmount ?? 0;
  final discVal = order.discount ?? 0;
  final taxLabel = (order.taxPercentage != null && order.taxPercentage != 0)
      ? 'Tax (${jsNumberToString(order.taxPercentage!)}%)'
      : 'Tax';

  if (!order.hasCoupon) {
    // ── Subtotal ──
    if (order.subtotal != null) {
      parts.add(
          _bytes('${padLine('Subtotal', formatMoney(order.subtotal), width)}\n'));
    }

    // ── Tax (printed above discount section) ──
    for (final row in order.summaryTaxDisplayRows(
      consolidateProductTax: receipt.effectiveShowProductTaxInSummary,
      fallbackTaxLabel: taxLabel,
      fallbackItems: items,
    )) {
      parts.add(_bytes(
          '${padLine(row.label, '+ ${formatMoney(row.amount)}', width)}\n'));
    }

    // ── Discount (only when > 0) ──
    if (discVal > 0) {
      parts.add(_bytes(
          '${padLine('Discount', '- ${formatMoney(discVal)}', width)}\n'));
    }
  } else {
    final subVal = order.subtotal ?? 0;
    final beforeCoupons = order.beforeGstExpandedCoupons;
    final afterCoupons = order.afterGstExpandedCoupons;
    final beforeGstTotal = order.beforeGstCouponDiscount;

    Future<void> emitCouponEntryLine(ReceiptCouponEntry entry) async {
      final cname = entry.couponName.trim().isNotEmpty
          ? entry.couponName.trim()
          : 'Coupon Discount';
      final amtStr = '- ${formatMoney(entry.actualDiscountAmount)}';
      await _appendPadOrRasterLine(
        parts,
        cname,
        amtStr,
        width,
        paperSize: receipt.paperSize,
      );
    }

    if (order.subtotal != null) {
      parts.add(
          _bytes('${padLine('Subtotal', formatMoney(subVal), width)}\n'));
    }

    if (discVal > 0) {
      parts.add(_bytes(
          '${padLine('Discount', '- ${formatMoney(discVal)}', width)}\n'));
    }

    for (final c in beforeCoupons) {
      await emitCouponEntryLine(c);
    }

    if ((discVal > 0 || beforeCoupons.isNotEmpty) && order.subtotal != null) {
      final taxableSubtotal =
          (subVal - discVal - beforeGstTotal).clamp(0.0, double.infinity);
      parts.add(_bytes(
          '${padLine('Taxable Subtotal', formatMoney(taxableSubtotal), width)}\n'));
    }

    for (final row in order.summaryTaxDisplayRows(
      consolidateProductTax: receipt.effectiveShowProductTaxInSummary,
      fallbackTaxLabel: taxLabel,
      fallbackItems: items,
    )) {
      parts.add(_bytes(
          '${padLine(row.label, '+ ${formatMoney(row.amount)}', width)}\n'));
    }

    if (afterCoupons.isNotEmpty) {
      if (order.subtotal != null) {
        final totalInclGst =
            ((subVal - discVal - beforeGstTotal).clamp(0.0, double.infinity)) +
                taxVal;
        parts.add(_bytes(
            '${padLine('Total Incl. GST', formatMoney(totalInclGst), width)}\n'));
      }
      for (final c in afterCoupons) {
        await emitCouponEntryLine(c);
      }
    }
  }

  if (order.deliveryFee > 0) {
    parts.add(_bytes('${padLine('Delivery Fee', '+ ${formatMoney(order.deliveryFee)}', width)}\n'));
  }

  // ── Total & Round-Off ──
  if (order.hasRoundOff) {
    final origTotal = order.effectiveOriginalAmount;
    final roAmt = order.roundOffAmount ?? 0.0;
    final payableTotal = order.effectivePayableAmount;
    final roType = order.effectiveRoundOffType;
    final roLabel = (width >= 40)
        ? 'Round-Off ($roType)'
        : 'Round-Off';
    final roSign = roAmt > 0 ? '+ ' : '- ';
    final roFormatted = '$roSign${formatMoney(roAmt.abs())}';

    parts.add(_bytes('${padLine('Total', formatMoney(origTotal), width)}\n'));
    parts.add(_bytes('${padLine(roLabel, roFormatted, width)}\n'));
    parts.addAll([
      _boldOn,
      _bytes('${padLine('Payable Amount', formatMoney(payableTotal), width)}\n'),
      _boldOff,
    ]);
  } else {
    parts.addAll([
      _boldOn,
      _bytes('${padLine('Total', formatMoney(order.total), width)}\n'),
      _boldOff,
    ]);
  }
  if (order.paymentMethod != null && order.paymentMethod!.trim().isNotEmpty) {
    if (order.isSplitPayment &&
        order.splitPayments != null &&
        order.splitPayments!.isNotEmpty) {
      parts.add(_bytes('${padLine('Payment', 'Split', width)}\n'));
      for (final split in order.splitPayments!) {
        final mName = split['payment_method']?.toString().trim() ??
            split['method']?.toString().trim() ??
            'Other';
        final amt = double.tryParse(split['amount']?.toString() ?? '') ?? 0.0;
        parts.add(_bytes('${padLine('  $mName', formatMoney(amt), width)}\n'));
      }
    } else {
      parts.add(
          _bytes('${padLine('Payment', order.paymentMethod!.trim(), width)}\n'));
    }
  }
  if (order.pointsRedeemed > 0) {
    parts.add(_bytes(
        '${padLine('Points Redeemed', '${order.pointsRedeemed} pts', width)}\n'));
  }
  if (order.pointsEarned > 0) {
    parts.add(_bytes(
        '${padLine('Points Earned', '+${order.pointsEarned} pts', width)}\n'));
  }
  if (order.totalRefundedAmount > 0) {
    parts.add(_bytes(
        '${padLine('Refunded Amount', '- ${formatMoney(order.totalRefundedAmount)}', width)}\n'));
    parts.addAll([
      _boldOn,
      _bytes('${padLine('Net Amount', formatMoney(order.netAmount), width)}\n'),
      _boldOff,
    ]);
    if (order.hasProportionalRefundDetails) {
      final rem = order.remainingSummary;
      parts.add(sep);
      parts.add(_bytes('Remaining After Refund:\n'));
      parts.add(_bytes(
          '${padLine('Rem. Subtotal', formatMoney(rem.subtotal), width)}\n'));
      final remSplit = RefundCalculator.splitCouponAmountProportional(
        rem.couponAmount,
        order.beforeGstCouponDiscount,
        order.afterGstCouponDiscount,
        order.couponDeductionMode ?? 'after_gst',
      );
      if ((order.discount ?? 0) > 0) {
        parts.add(_bytes(
            '${padLine('Rem. Discount', '- ${formatMoney(rem.discountAmount)}', width)}\n'));
      }
      if (remSplit.beforeGst > 0) {
        parts.add(_bytes(
            '${padLine('Rem. Coupon', '- ${formatMoney(remSplit.beforeGst)}', width)}\n'));
      }
      for (final row in order.remainingSummaryTaxDisplayRows(
        consolidateProductTax: receipt.effectiveShowProductTaxInSummary,
      )) {
        parts.add(_bytes(
            '${padLine(row.label, '+ ${formatMoney(row.amount)}', width)}\n'));
      }
      if (remSplit.afterGst > 0) {
        parts.add(_bytes(
            '${padLine('Rem. Coupon', '- ${formatMoney(remSplit.afterGst)}', width)}\n'));
      }
      if (rem.hasRoundOff || (order.hasRoundOff && rem.payableAmount > 0)) {
        final remRo = rem.roundOffAmount;
        final remRoType = order.effectiveRoundOffType;
        final remRoLabel = (width >= 40) ? 'Rem. Round-Off ($remRoType)' : 'Rem. Round-Off';
        final remRoStr = remRo == 0
            ? formatMoney(0)
            : '${remRo > 0 ? '+ ' : '- '}${formatMoney(remRo.abs())}';
        parts.add(_bytes('${padLine('Rem. Total', formatMoney(rem.originalAmount), width)}\n'));
        parts.add(_bytes('${padLine(remRoLabel, remRoStr, width)}\n'));
        parts.addAll([
          _boldOn,
          _bytes('${padLine('Rem. Payable Amount', formatMoney(rem.payableAmount), width)}\n'),
          _boldOff,
        ]);
      } else {
        parts.addAll([
          _boldOn,
          _bytes('${padLine('Rem. Final Total', formatMoney(rem.finalTotal), width)}\n'),
          _boldOff,
        ]);
      }
    }
  }
  if (order.refundDestinationTotals.isNotEmpty) {
    if (order.totalRefundedAmount > 0 && order.hasProportionalRefundDetails) {
      parts.add(sep);
    }
    parts.add(_bytes('Refund Details:\n'));
    for (final d in order.refundDestinationTotals) {
      final m = d['refund_method']?.toString().trim() ?? 'Cash';
      final amt = double.tryParse(d['amount']?.toString() ?? '') ?? 0.0;
      if (amt > 0) {
        parts.add(_bytes('${padLine('  $m Refund', formatMoney(amt), width)}\n'));
      }
    }
    final refundSummaryTotal =
        order.totalRefundedAmount > 0 ? order.totalRefundedAmount : order.total;
    if (refundSummaryTotal != null) {
      parts.add(_bytes(
          '${padLine('  Total Refunded', formatMoney(refundSummaryTotal), width)}\n'));
    }
  }
  parts.addAll([
    sep,

    // ── "Thank You!" centered ──
    _alignCenter,
    _boldOn,
    _bytes('Thank You!\n'),
    _boldOff,

    // ── "Powered by IQ POS" centered ──
    _bytes('Powered by IQ POS\n'),

    _feed,
    _cut,
  ]);

  return _concat(parts);
}

/// Builds the kitchen ticket — what to cook, and nothing else.
///
/// Deliberately not a variant of the receipt: no logo, no address block, no
/// prices, no totals and no "Thank You". A ticket that carried a total could be
/// handed to a customer by mistake, and the money on it would be a promise the
/// till never made. What stays is the order number to call it back by, the
/// destination (table or customer), the time, and the dishes at double size.
///
/// When [ReceiptData.kitchenAmendment] is set, the dishes are printed as two
/// headed sections rather than one list: [ReceiptData.voidedItems] under VOID,
/// [ReceiptData.items] under NEW PRODUCTS. Each heading appears only when it
/// has lines beneath it, so a press that only added food never prints an empty
/// VOID heading for a cook to double-take at.
///
/// One ticket carries both. They are opposite instructions sharing dish names,
/// and splitting them across two pieces of paper means one can be picked up
/// without the other.
///
/// Synchronous in substance — it decodes no image — but returns a Future to
/// match [buildReceiptBuffer]'s signature.
Future<Uint8List> buildKitchenTicketBuffer(ReceiptData receipt) async {
  final width = charsPerLine[receipt.paperSize] ?? charsPerLine[PaperSize.mm80]!;
  final sep = _bytes('${'-' * width}\n');

  final order = receipt.order;
  final dateObj = order.createdAt ?? DateTime.now();

  final headingSize = _headingSizeFor(receipt.paperSize);
  final parts = <Uint8List>[
    _init,
    _setLeftMarginZero,
  ];

  final groupHeader = receipt.printerGroupName?.trim();
  parts.addAll([
    // ── Title ──
    _alignCenter,
    headingSize,
    _boldOn,
    _bytes('KITCHEN\n'),
  ]);
  if (groupHeader != null && groupHeader.isNotEmpty) {
    if (needsUnicodeRaster(groupHeader)) {
      final raster = await rasterizeTextLineToEscPos(
        groupHeader,
        paperSize: receipt.paperSize,
        bold: true,
        doubleSize: true,
        center: true,
      );
      if (raster.isNotEmpty) {
        parts.add(raster);
      } else {
        parts.add(_bytes('$groupHeader\n'));
      }
    } else {
      parts.add(_bytes('$groupHeader\n'));
    }
  }
  parts.addAll([
    _boldOff,
    _sizeNormal,
    sep,

    // ── Order number, big enough to call across the pass ──
    _alignCenter,
    headingSize,
    _boldOn,
    _bytes('${order.orderNumber ?? ''}\n'),
    _boldOff,
    _sizeNormal,
  ]);

  // ── Destination ──
  //
  // A dine-in ticket belongs to a table; a quick sale belongs to a name, and
  // falls back to the order type when the customer gave none.
  final isDineIn = order.orderType == 'DineIn';
  final tableName = (order.tableName?.isNotEmpty ?? false ? order.tableName! : 'Dine In');
  final paxSuffix = (order.pax != null && order.pax! > 0) ? ' (${order.pax} Pax)' : '';
  final destination = isDineIn
      ? '$tableName$paxSuffix'
      : (order.customerName?.isNotEmpty ?? false
          ? order.customerName!
          : 'Quick Sale');

  if (needsUnicodeRaster(destination)) {
    final raster = await rasterizeTextLineToEscPos(
      destination,
      paperSize: receipt.paperSize,
      bold: true,
      center: true,
    );
    if (raster.isNotEmpty) {
      parts.add(raster);
    } else {
      parts.addAll([_alignCenter, _boldOn, _bytes('$destination\n'), _boldOff]);
    }
  } else {
    parts.addAll([
      _alignCenter,
      _boldOn,
      _bytes('$destination\n'),
      _boldOff,
    ]);
  }

  if (order.terminalName != null && order.terminalName!.isNotEmpty) {
    await _appendTextOrRasterLine(
      parts,
      order.terminalName!,
      paperSize: receipt.paperSize,
      center: true,
    );
  }

  parts.addAll([
    _alignLeft,
    _bytes(
        '${padLine('Date: ${formatReceiptDate(dateObj)}', 'Time: ${formatReceiptTime(dateObj)}', width)}\n'),
    sep,
  ]);

  // ── Dishes ──
  //
  // Two lines per item rather than the receipt's single columnar row: the name
  // is printed double-size, which halves the usable width, and a truncated dish
  // name is a wrong dish. The quantity leads its own line for the same reason.
  Future<void> addDishes(List<ReceiptItem> items) async {
    for (final item in items) {
      await _appendKitchenDishLinesAsync(
        parts,
        item,
        width: width,
        paperSize: receipt.paperSize,
      );
    }
  }

  void addSectionHeading(String heading) {
    parts.addAll([
      _alignCenter,
      headingSize,
      _boldOn,
      _bytes('$heading\n'),
      _boldOff,
      _sizeNormal,
      sep,
      _alignLeft,
    ]);
  }

  if (receipt.kitchenAmendment || receipt.voidedItems.isNotEmpty) {
    // Voids lead. When a press both cancels and adds, the cancelled dish may be
    // the one already on the stove, so the stop is read before the start.
    //
    // Each heading is conditional on having lines under it. An empty VOID on a
    // ticket that only added food is worse than noise — it is a cook stopping
    // to work out what was cancelled, in the middle of service.
    if (receipt.voidedItems.isNotEmpty) {
      addSectionHeading(kitchenVoidHeading);
      await addDishes(receipt.voidedItems);
    }
    if (receipt.items.isNotEmpty) {
      addSectionHeading(kitchenNewItemsHeading);
      await addDishes(receipt.items);
    }
  } else {
    // A first ticket is the whole order, not an amendment. No headings: there
    // is nothing to distinguish it from, and this is the paper the pass has
    // always been handed.
    await addDishes(receipt.items);
  }

  parts.addAll([
    sep,
    _alignCenter,
    _bytes('** KITCHEN COPY **\n'),
    _feed,
    _cut,
  ]);

  return _concat(parts);
}

/// Builds the raw ESC/POS byte stream for a VOID ORDER ticket.
///
/// Printed when an order in Dine-In or Quick Sale is voided.
/// Lists every product removed with its quantity, modifiers, combos,
/// and total voided item count so the kitchen/cashier knows items were removed.
Future<Uint8List> buildVoidTicketBuffer(ReceiptData receipt) async {
  final width = charsPerLine[receipt.paperSize] ?? charsPerLine[PaperSize.mm80]!;
  final sep = _bytes('${'=' * width}\n');
  final thinSep = _bytes('${'-' * width}\n');

  final order = receipt.order;
  final dateObj = order.createdAt ?? DateTime.now();

  final headingSize = _headingSizeFor(receipt.paperSize);
  final parts = <Uint8List>[
    _init,
    _setLeftMarginZero,
  ];

  parts.addAll([
    // ── Header / Title ──
    _alignCenter,
    headingSize,
    _boldOn,
    _bytes('*** VOID ORDER ***\n'),
    _boldOff,
    _sizeNormal,
    sep,

    // ── Order Number ──
    _alignCenter,
    headingSize,
    _boldOn,
    _bytes('${order.orderNumber ?? ''}\n'),
    _boldOff,
    _sizeNormal,
  ]);

  // ── Destination (Table or Customer / Quick Sale) ──
  final isDineIn = order.orderType == 'DineIn';
  final tableName = (order.tableName?.isNotEmpty ?? false ? order.tableName! : 'Dine In');
  final paxSuffix = (order.pax != null && order.pax! > 0) ? ' (${order.pax} Pax)' : '';
  final destination = isDineIn
      ? '$tableName$paxSuffix'
      : (order.customerName?.isNotEmpty ?? false
          ? order.customerName!
          : 'Quick Sale');

  if (needsUnicodeRaster(destination)) {
    final raster = await rasterizeTextLineToEscPos(
      destination,
      paperSize: receipt.paperSize,
      bold: true,
      center: true,
    );
    if (raster.isNotEmpty) {
      parts.add(raster);
    } else {
      parts.addAll([_alignCenter, _boldOn, _bytes('$destination\n'), _boldOff]);
    }
  } else {
    parts.addAll([
      _alignCenter,
      _boldOn,
      _bytes('$destination\n'),
      _boldOff,
    ]);
  }

  if (order.terminalName != null && order.terminalName!.isNotEmpty) {
    await _appendTextOrRasterLine(
      parts,
      order.terminalName!,
      paperSize: receipt.paperSize,
      center: true,
    );
  }

  parts.addAll([
    _alignLeft,
    _bytes(
        '${padLine('Date: ${formatReceiptDate(dateObj)}', 'Time: ${formatReceiptTime(dateObj)}', width)}\n'),
    thinSep,
    _alignCenter,
    headingSize,
    _boldOn,
    _bytes('VOIDED ITEMS\n'),
    _boldOff,
    _sizeNormal,
    thinSep,
    _alignLeft,
  ]);

  // ── Voided Dishes ──
  final voidItems = receipt.voidedItems.isNotEmpty ? receipt.voidedItems : receipt.items;
  int totalQty = 0;
  for (final item in voidItems) {
    totalQty += item.quantity;
    await _appendKitchenDishLinesAsync(
      parts,
      item,
      width: width,
      paperSize: receipt.paperSize,
    );
  }

  parts.addAll([
    thinSep,
    _alignLeft,
    _boldOn,
    _bytes('Total Voided Items: $totalQty\n'),
    _boldOff,
    sep,
    _alignCenter,
    _boldOn,
    _bytes('** ALL ITEMS REMOVED **\n'),
    _boldOff,
    _bytes('Order Cancelled / Voided\n'),
    _feed,
    _cut,
  ]);

  return _concat(parts);
}

/// Heading over quantity the kitchen was already told about and must now stop
/// — a reduced line, or a dish deleted outright.
const String kitchenVoidHeading = 'VOID';

/// Heading over food added since the kitchen last heard about this order.
const String kitchenNewItemsHeading = 'NEW PRODUCTS';

/// Reproduces JavaScript's `Number -> String` conversion so the tax label
/// reads `Tax (5%)` rather than `Tax (5.0%)` for whole percentages.
String jsNumberToString(num value) {
  if (value == value.roundToDouble() && value.abs() < 1e21) {
    return value.toInt().toString();
  }
  var s = value.toString();
  if (s.contains('.')) {
    s = s.replaceFirst(RegExp(r'0+$'), '');
    if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  }
  return s;
}

// ══════════════════════════════════════════════════════
//  CASH DRAWER & CASH FLOAT THERMAL FORMATTING
// ══════════════════════════════════════════════════════

/// Generates standard ESC/POS pulse command bytes to trigger physical cash drawer kick.
/// Emits dual pulses (pin 2 and pin 5) to guarantee compatibility across all drawer wiring standards.
Uint8List buildCashDrawerKick() {
  final pin2Pulse = Uint8List.fromList([0x1B, 0x70, 0x00, 0x19, 0xFA]);
  final pin5Pulse = Uint8List.fromList([0x1B, 0x70, 0x01, 0x19, 0xFA]);
  return _concat([pin2Pulse, pin5Pulse]);
}

/// Builds an audit slip for manual Cash Movement (Cash In, Cash Out, Safe Drop).
Uint8List buildCashMovementSlip({
  required String businessName,
  String? address,
  String? addrLine1,
  String? addrLine2,
  String? phoneNumber,
  required String slipType,
  required String shiftNumber,
  required String terminalName,
  required String cashierName,
  required double amount,
  required String reason,
  String? notes,
  DateTime? timestamp,
  String paperSize = PaperSize.mm80,
  Uint8List? prebuiltLogoEscPos,
}) {
  final width = charsPerLine[paperSize] ?? 48;
  final sep = _bytes('${'-' * width}\n');
  final dSep = _bytes('${'=' * width}\n');

  final timeStr = (timestamp ?? DateTime.now()).toString().substring(0, 19);

  final parts = <Uint8List>[
    _init,
    _setLeftMarginZero,
    _alignCenter,
    if (prebuiltLogoEscPos != null && prebuiltLogoEscPos.isNotEmpty) prebuiltLogoEscPos,
    if (businessName.trim().isNotEmpty) ...[
      _boldOn,
      _bytes('${businessName.trim()}\n'),
      _boldOff,
    ],
    if (address != null && address.trim().isNotEmpty) _bytes('${address.trim()}\n'),
    if (addrLine1 != null && addrLine1.trim().isNotEmpty && addrLine1.trim() != address?.trim()) _bytes('${addrLine1.trim()}\n'),
    if (addrLine2 != null && addrLine2.trim().isNotEmpty) _bytes('${addrLine2.trim()}\n'),
    if (phoneNumber != null && phoneNumber.trim().isNotEmpty) _bytes('Tel: ${phoneNumber.trim()}\n'),
    dSep,
    _boldOn,
    _headingSizeFor(paperSize),
    _bytes('*** $slipType ***\n'),
    _sizeNormal,
    _bytes('CASH DRAWER VOUCHER\n'),
    _boldOff,
    dSep,
    _alignLeft,
    _bytes('${padLine('Date & Time:', timeStr, width)}\n'),
    _bytes('${padLine('Shift #:', shiftNumber, width)}\n'),
    _bytes('${padLine('Terminal:', terminalName, width)}\n'),
    _bytes('${padLine('Cashier:', cashierName, width)}\n'),
    sep,
    _boldOn,
    _bytes('${padLine('Amount:', 'Rs ${amount.toStringAsFixed(2)}', width)}\n'),
    _boldOff,
    _bytes('${padLine('Reason:', reason, width)}\n'),
    if (notes != null && notes.trim().isNotEmpty) ...[
      _bytes('Notes: ${notes.trim()}\n'),
    ],
    sep,
    _bytes('\n\n'),
    _bytes('${padLine('Cashier Signature', 'Manager Signature', width)}\n'),
    _bytes('${padLine('_________________', '_________________', width)}\n'),
    _feed,
    _cut,
  ];

  return _concat(parts);
}

enum ThermalLineAlign { left, center }

/// Structured 4-column report row (`Qty | RQty | Item | Price`) attached to
/// Tamil/mixed Product & Category Report lines so async rasterization pins
/// every column to the exact thermal header positions without wrapping `Price`.
class ThermalReportRowColumns {
  final String qty;
  final String rqty;
  final String item;
  final String price;
  final bool isModifier;

  const ThermalReportRowColumns({
    required this.qty,
    required this.rqty,
    required this.item,
    required this.price,
    this.isModifier = false,
  });
}

/// Single formatted line shared identically between on-screen receipt preview
/// and ESC/POS thermal printing.
class ThermalReceiptLine {
  final String text;
  final ThermalLineAlign align;
  final bool bold;
  final bool doubleSize;
  final bool isSeparator;
  final ThermalReportRowColumns? reportColumns;

  const ThermalReceiptLine(
    this.text, {
    this.align = ThermalLineAlign.left,
    this.bold = false,
    this.doubleSize = false,
    this.isSeparator = false,
    this.reportColumns,
  });
}

/// Converts [lines] into raw ESC/POS thermal printer bytes.
Uint8List encodeThermalReceiptLines(
  List<ThermalReceiptLine> lines, {
  Uint8List? prebuiltLogoEscPos,
  String paperSize = PaperSize.mm80,
}) {
  final headingSize = _headingSizeFor(paperSize);
  final parts = <Uint8List>[
    _init,
    _setLeftMarginZero,
  ];
  if (prebuiltLogoEscPos != null && prebuiltLogoEscPos.isNotEmpty) {
    parts.addAll([_alignCenter, prebuiltLogoEscPos]);
  }
  ThermalLineAlign? currentAlign;

  for (final line in lines) {
    if (currentAlign != line.align) {
      parts.add(
          line.align == ThermalLineAlign.center ? _alignCenter : _alignLeft);
      currentAlign = line.align;
    }
    if (line.bold) parts.add(_boldOn);
    if (line.doubleSize) parts.add(headingSize);
    parts.add(_bytes('${line.text}\n'));
    if (line.doubleSize) parts.add(_sizeNormal);
    if (line.bold) parts.add(_boldOff);
  }

  parts.addAll([_feed, _cut]);
  return _concat(parts);
}

/// Async variant of [encodeThermalReceiptLines] that rasterizes Tamil or other
/// non-ASCII lines (mixed English + Tamil included) into 1-bit `GS v 0` bitmaps
/// while leaving pure ASCII lines byte-for-byte identical.
Future<Uint8List> encodeThermalReceiptLinesAsync(
  List<ThermalReceiptLine> lines, {
  Uint8List? prebuiltLogoEscPos,
  String paperSize = PaperSize.mm80,
}) async {
  final is58 = paperSize == PaperSize.mm58;
  final headingSize = _headingSizeFor(paperSize);
  final parts = <Uint8List>[
    _init,
    _setLeftMarginZero,
  ];
  if (prebuiltLogoEscPos != null && prebuiltLogoEscPos.isNotEmpty) {
    parts.addAll([_alignCenter, prebuiltLogoEscPos]);
  }
  ThermalLineAlign? currentAlign;

  for (final line in lines) {
    final reportCols = line.reportColumns;
    if (reportCols != null &&
        (needsUnicodeRaster(reportCols.item) ||
            needsUnicodeRaster(reportCols.qty) ||
            needsUnicodeRaster(reportCols.rqty) ||
            needsUnicodeRaster(reportCols.price))) {
      final modIndent = is58 ? 18.0 : 22.0;
      final raster = await rasterizeReportRowToEscPos(
        qty: reportCols.qty,
        rqty: reportCols.rqty,
        item: reportCols.item,
        price: reportCols.price,
        paperSize: paperSize,
        bold: line.bold,
        itemIndentPx: reportCols.isModifier ? modIndent : 0.0,
      );
      if (raster.isNotEmpty) {
        parts.add(raster);
        continue;
      }
    }
    if (needsUnicodeRaster(line.text)) {
      final raster = await rasterizeTextLineToEscPos(
        line.text,
        paperSize: paperSize,
        bold: line.bold,
        doubleSize: line.doubleSize,
        center: line.align == ThermalLineAlign.center,
      );
      if (raster.isNotEmpty) {
        parts.add(raster);
        continue;
      }
    }
    if (currentAlign != line.align) {
      parts.add(
          line.align == ThermalLineAlign.center ? _alignCenter : _alignLeft);
      currentAlign = line.align;
    }
    if (line.bold) parts.add(_boldOn);
    if (line.doubleSize) parts.add(headingSize);
    parts.add(_bytes('${line.text}\n'));
    if (line.doubleSize) parts.add(_sizeNormal);
    if (line.bold) parts.add(_boldOff);
  }

  parts.addAll([_feed, _cut]);
  return _concat(parts);
}

List<String> _wrapThermalText(String text, int width) {
  final trimmed = text.trimRight();
  if (trimmed.isEmpty) return [''];
  if (trimmed.length <= width) return [trimmed];
  final out = <String>[];
  var remaining = trimmed;
  while (remaining.length > width) {
    var split = remaining.lastIndexOf(' ', width);
    if (split <= 0) split = width;
    out.add(remaining.substring(0, split).trimRight());
    remaining = remaining.substring(split).trimLeft();
  }
  if (remaining.isNotEmpty) out.add(remaining);
  return out;
}

/// Builds the formatted line list for End-of-Shift / Terminal / Today's Z-Report.
List<ThermalReceiptLine> buildShiftZReportLines({
  required String businessName,
  String? address,
  String? addrLine1,
  String? addrLine2,
  String? phoneNumber,
  required Map<String, dynamic> summary,
  String paperSize = PaperSize.mm80,
  bool includeDetailedRevenue = false,
  bool isTodaysReport = false,
}) {
  final width = charsPerLine[paperSize] ?? 48;
  final sep = '-' * width;
  final dSep = '=' * width;

  String formatRs(num? amt) => 'Rs ${(amt ?? 0).toDouble().toStringAsFixed(2)}';
  double parseNum(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    return double.tryParse(val.toString()) ?? 0.0;
  }
  double? parseNullableNum(dynamic val) {
    if (val == null) return null;
    if (val is num) return val.toDouble();
    return double.tryParse(val.toString());
  }
  int parseCount(dynamic val) {
    if (val == null) return 0;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString()) ?? 0;
  }
  String formatShortTs(dynamic raw) {
    if (raw == null) return '-';
    final s = raw.toString().trim();
    if (s.isEmpty) return '-';
    final hasZone = s.endsWith('Z') || RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(s);
    final parsed = DateTime.tryParse(s);
    if (parsed != null) {
      final dt = hasZone ? parsed.toLocal() : parsed;
      final y = dt.year.toString().padLeft(4, '0');
      final m = dt.month.toString().padLeft(2, '0');
      final d = dt.day.toString().padLeft(2, '0');
      final hh = dt.hour.toString().padLeft(2, '0');
      final mm = dt.minute.toString().padLeft(2, '0');
      return '$y-$m-$d $hh:$mm';
    }
    return s.length >= 16 ? s.substring(0, 16) : s;
  }

  final shiftNumber = summary['shift_number']?.toString() ?? 'SHIFT-UNKNOWN';
  final terminalName = summary['terminal_name']?.toString() ?? 'Primary Terminal';
  final terminalType = summary['terminal_type']?.toString() ?? 'Primary';
  final isTerminalReport = summary['is_terminal_report'] == true;
  final isToday = isTodaysReport ||
      summary['is_todays_report'] == true ||
      shiftNumber.startsWith('TODAY') ||
      shiftNumber.startsWith('SUMMARY');
  final isOpenShift = summary['status']?.toString() == 'Open';
  final openedBy = summary['opened_by']?.toString() ?? 'Staff';
  final closedBy = summary['closed_by']?.toString() ??
      (isOpenShift ? 'Active' : 'Staff');
  final openedAt = formatShortTs(summary['opened_at']);
  final closedAt = summary['closed_at'] != null
      ? formatShortTs(summary['closed_at'])
      : (isOpenShift ? 'In Progress' : '-');

  final openingFloat = parseNum(summary['opening_float']);
  final cashIn = parseNum(summary['cash_in']);
  final cashOut = parseNum(summary['cash_out']);
  final cashSales = parseNum(summary['cash_sales']);
  final cashOrders = parseCount(summary['cash_order_count']);
  final cashRefunds = parseNum(summary['cash_refunds']);
  final cashRefundCnt = parseCount(summary['cash_refund_count']);

  final computedExpectedCash =
      openingFloat + cashIn - cashOut + cashSales - cashRefunds;
  final expectedCash =
      parseNullableNum(summary['expected_cash']) ?? computedExpectedCash;
  final actualCash = parseNullableNum(summary['actual_cash']);
  final discrepancy = parseNullableNum(summary['discrepancy']);

  final cardSales = parseNum(summary['card_sales']);
  final cardOrders = parseCount(summary['card_order_count']);
  final upiSales = parseNum(summary['upi_sales']);
  final upiOrders = parseCount(summary['upi_order_count']);
  final creditsSales = parseNum(summary['credits_sales'] ?? summary['total_credits_sales'] ?? summary['credits']);
  final pointsSales = parseNum(summary['points_sales'] ?? summary['total_points_sales'] ?? summary['points']);
  final otherSales = parseNum(summary['other_sales']);
  final otherOrders = parseCount(summary['other_order_count']);

  final breakdownList = <Map<String, dynamic>>[];
  final rawBreakdown = summary['payment_breakdown'];
  if (rawBreakdown is List) {
    for (final entry in rawBreakdown) {
      if (entry is Map) {
        breakdownList.add(Map<String, dynamic>.from(entry));
      }
    }
  }

  final grossSales = parseNullableNum(summary['gross_sales']) ??
      (cashSales + cardSales + upiSales + creditsSales + pointsSales + otherSales);
  final totalRefunds =
      parseNullableNum(summary['total_refunds']) ?? cashRefunds;
  final netSales =
      parseNullableNum(summary['net_sales']) ?? (grossSales - totalRefunds);

  String discrepancyLabel = '[BALANCED]';
  if (discrepancy != null) {
    if (discrepancy > 0.005) {
      discrepancyLabel = '[OVER +${formatRs(discrepancy)}]';
    } else if (discrepancy < -0.005) {
      discrepancyLabel = '[SHORT -${formatRs(discrepancy.abs())}]';
    }
  }

  final lines = <ThermalReceiptLine>[
    if (businessName.trim().isNotEmpty)
      ThermalReceiptLine(businessName.trim(), align: ThermalLineAlign.center, bold: true),
    if (address != null && address.trim().isNotEmpty)
      ThermalReceiptLine(address.trim(), align: ThermalLineAlign.center),
    if (addrLine1 != null && addrLine1.trim().isNotEmpty && addrLine1.trim() != address?.trim())
      ThermalReceiptLine(addrLine1.trim(), align: ThermalLineAlign.center),
    if (addrLine2 != null && addrLine2.trim().isNotEmpty)
      ThermalReceiptLine(addrLine2.trim(), align: ThermalLineAlign.center),
    if (phoneNumber != null && phoneNumber.trim().isNotEmpty)
      ThermalReceiptLine('Tel: ${phoneNumber.trim()}', align: ThermalLineAlign.center),
    ThermalReceiptLine(dSep, align: ThermalLineAlign.center, isSeparator: true),
    ThermalReceiptLine(
      isTerminalReport ? 'TERMINAL Z-REPORT' : '*** SHIFT Z-REPORT ***',
      align: ThermalLineAlign.center,
      bold: true,
      doubleSize: true,
    ),
    ThermalReceiptLine(
      isTerminalReport
          ? 'TERMINAL SHIFT (${terminalType.toUpperCase()})'
          : 'END OF SHIFT RECONCILIATION',
      align: ThermalLineAlign.center,
      bold: true,
    ),
    ThermalReceiptLine(dSep, align: ThermalLineAlign.center, isSeparator: true),
    ThermalReceiptLine(padLine('Shift #:', shiftNumber, width)),
    ThermalReceiptLine(padLine(
      'Terminal:',
      isTerminalReport ? '$terminalName ($terminalType)' : terminalName,
      width,
    )),
    ThermalReceiptLine(padLine('Opened At:', openedAt, width)),
    ThermalReceiptLine(padLine('Closed At:', closedAt, width)),
    ThermalReceiptLine(padLine('Opened By:', openedBy, width)),
    ThermalReceiptLine(padLine('Closed By:', closedBy, width)),
    ThermalReceiptLine(sep, isSeparator: true),
    ThermalReceiptLine('--- CASH RECONCILIATION ---', bold: true),
    if (!isToday) ...[
      ThermalReceiptLine(padLine('Opening Float:', formatRs(openingFloat), width)),
      ThermalReceiptLine(padLine(width <= 32 ? '(+) Cash In:' : '(+) Cash In / Float In:', formatRs(cashIn), width)),
      ThermalReceiptLine(padLine(width <= 32 ? '(-) Cash Out:' : '(-) Cash Out / Payouts:', formatRs(cashOut), width)),
    ],
    ThermalReceiptLine(padLine(
      width <= 32 ? '(+) Cash Sales ($cashOrders):' : '(+) Cash Sales ($cashOrders orders):',
      formatRs(cashSales),
      width,
    )),
    ThermalReceiptLine(padLine(
      width <= 32 ? '(-) Cash Refunds ($cashRefundCnt):' : '(-) Cash Refunds ($cashRefundCnt refunds):',
      formatRs(cashRefunds),
      width,
    )),
    if (!isToday) ...[
      ThermalReceiptLine(sep, isSeparator: true),
      ThermalReceiptLine(padLine(width <= 32 ? 'Expected Cash:' : 'Expected in Drawer:', formatRs(expectedCash), width), bold: true),
      if (actualCash != null)
        ThermalReceiptLine(padLine(width <= 32 ? 'Actual Cash:' : 'Actual Counted Cash:', formatRs(actualCash), width), bold: true),
      if (discrepancy != null)
        ThermalReceiptLine(padLine(width <= 32 ? 'Discrepancy:' : 'Discrepancy (Variance):', discrepancyLabel, width), bold: true),
    ],
    ThermalReceiptLine(sep, isSeparator: true),
  ];

  if (isTerminalReport) {
    lines.add(const ThermalReceiptLine('--- PAYMENT DETAILS ---', bold: true));
    if (breakdownList.isNotEmpty) {
      for (final item in breakdownList) {
        final pmName = item['payment_method']?.toString() ?? 'Cash';
        final cnt = parseCount(item['order_count']);
        final amt = parseNum(item['total_amount']);
        lines.add(ThermalReceiptLine(padLine('$pmName ($cnt orders):', formatRs(amt), width)));
      }
    } else if (cashOrders > 0 || cardOrders > 0 || upiOrders > 0 || otherOrders > 0 || grossSales > 0) {
      if (cashSales > 0 || cashOrders > 0) {
        lines.add(ThermalReceiptLine(padLine('Cash ($cashOrders orders):', formatRs(cashSales), width)));
      }
      if (cardSales > 0 || cardOrders > 0) {
        lines.add(ThermalReceiptLine(padLine('Credit Card ($cardOrders orders):', formatRs(cardSales), width)));
      }
      if (upiSales > 0 || upiOrders > 0) {
        lines.add(ThermalReceiptLine(padLine('UPI / QR Pay ($upiOrders orders):', formatRs(upiSales), width)));
      }
      if (otherSales > 0 || otherOrders > 0) {
        lines.add(ThermalReceiptLine(padLine(
          otherOrders > 0 ? 'Other Non-Cash ($otherOrders orders):' : 'Other Non-Cash:',
          formatRs(otherSales),
          width,
        )));
      }
    } else {
      lines.add(const ThermalReceiptLine('No payments recorded on terminal'));
    }
  } else {
    final customMethods = breakdownList.where((item) {
      final pm = (item['payment_method']?.toString() ?? '').trim().toLowerCase();
      return pm.isNotEmpty &&
          pm != 'cash' &&
          !pm.contains('card') &&
          !pm.contains('upi') &&
          !pm.contains('qr') &&
          !pm.contains('credit') &&
          !pm.contains('point');
    }).toList();

    lines.add(const ThermalReceiptLine('--- OTHER PAYMENT METHODS ---', bold: true));
    if (customMethods.isNotEmpty) {
      for (final item in customMethods) {
        lines.add(ThermalReceiptLine(padLine(
          '${item['payment_method']} (${parseCount(item['order_count'])} orders):',
          formatRs(parseNum(item['total_amount'])),
          width,
        )));
      }
    } else if (otherSales > 0 || otherOrders > 0) {
      lines.add(ThermalReceiptLine(padLine(
        otherOrders > 0 ? 'Other Non-Cash ($otherOrders orders):' : 'Other Non-Cash:',
        formatRs(otherSales),
        width,
      )));
    } else {
      lines.add(const ThermalReceiptLine('None'));
    }
  }

  // --- TOTAL REFUNDS ---
  final rawRefundBreakdown = summary['refund_breakdown'];
  final refundBreakdownList = rawRefundBreakdown is List
      ? rawRefundBreakdown.whereType<Map>().toList()
      : <Map>[];
  final nonCashRefunds = parseNum(summary['non_cash_refunds']);
  final nonCashRefundCnt = parseCount(summary['non_cash_refund_count']);
  final totalRefundCnt = parseCount(summary['total_refund_count']);
  final totalRefundedOrders = parseCount(summary['total_refunded_orders'] ??
      summary['refunded_order_count'] ??
      summary['total_refund_count'] ??
      totalRefundCnt);

  lines.add(ThermalReceiptLine(sep, isSeparator: true));
  lines.add(const ThermalReceiptLine('--- TOTAL REFUNDS ---', bold: true));
  lines.add(ThermalReceiptLine(padLine('Total Refunded Orders:', '$totalRefundedOrders', width)));
  if (refundBreakdownList.isNotEmpty) {
    for (final item in refundBreakdownList) {
      final pm = item['payment_method']?.toString() ?? 'Cash';
      final cnt = parseCount(item['refunded_order_count'] ?? item['order_count'] ?? item['refund_count']);
      final amt = parseNum(item['total_amount'] ?? item['refund_amount']);
      final label = isToday ? '$pm:' : '$pm ($cnt orders):';
      lines.add(ThermalReceiptLine(padLine(label, formatRs(amt), width)));
    }
  } else if (totalRefunds > 0) {
    if (cashRefunds > 0) {
      final label = isToday ? 'Cash:' : 'Cash ($cashRefundCnt orders):';
      lines.add(ThermalReceiptLine(padLine(label, formatRs(cashRefunds), width)));
    }
    if (nonCashRefunds > 0) {
      final label = isToday ? 'Non-Cash:' : 'Non-Cash ($nonCashRefundCnt orders):';
      lines.add(ThermalReceiptLine(padLine(label, formatRs(nonCashRefunds), width)));
    }
  } else {
    lines.add(const ThermalReceiptLine('No refunds recorded'));
  }
  lines.add(ThermalReceiptLine(padLine('Total Refund Amount:', formatRs(totalRefunds), width), bold: true));

  if (includeDetailedRevenue) {
    final rawZRev = summary['z_report_revenue'];
    final rev = rawZRev is Map
        ? Map<String, dynamic>.from(rawZRev)
        : <String, dynamic>{};
    final hasRev = rev.isNotEmpty;

    final revGrossSales = hasRev ? parseNum(rev['gross_sales']) : grossSales;
    final revDiscount =
        hasRev ? parseNum(rev['discount']) : parseNum(summary['discount']);
    final revGst = hasRev ? parseNum(rev['gst']) : parseNum(summary['gst']);
    final revTbForProd = (rev['tax_breakdown'] is List &&
            (rev['tax_breakdown'] as List).isNotEmpty)
        ? rev['tax_breakdown']
        : summary['tax_breakdown'];
    final revProductBasedTax = rev.containsKey('product_based_tax')
        ? parseNum(rev['product_based_tax'])
        : (summary.containsKey('product_based_tax')
            ? parseNum(summary['product_based_tax'])
            : OrderTaxBreakdownItem.parseList(revTbForProd)
                .where((t) => t.taxSource == 'product_wise')
                .fold<double>(0.0, (s, t) => s + t.taxAmount));

    final rawCb = rev['coupon_breakdown'] ?? summary['coupon_breakdown'];
    final cb = rawCb is Map
        ? Map<String, dynamic>.from(rawCb)
        : <String, dynamic>{};

    List<Map<String, dynamic>> parseCouponItems(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }

    final discountItems = parseCouponItems(cb['discount_items']);
    final promoItems = parseCouponItems(cb['promo_code_items']);
    final voucherItems = parseCouponItems(cb['voucher_items']);

    final totalCouponDiscount = cb.containsKey('total_coupon_discount')
        ? parseNum(cb['total_coupon_discount'])
        : discountItems.fold<double>(0.0, (s, e) => s + parseNum(e['amount']));
    final totalCouponPromoCode = cb.containsKey('total_coupon_promo_code')
        ? parseNum(cb['total_coupon_promo_code'])
        : promoItems.fold<double>(0.0, (s, e) => s + parseNum(e['amount']));
    final totalCouponVoucher = cb.containsKey('total_coupon_voucher')
        ? parseNum(cb['total_coupon_voucher'])
        : voucherItems.fold<double>(0.0, (s, e) => s + parseNum(e['amount']));

    final computedTotalCoupons =
        totalCouponDiscount + totalCouponPromoCode + totalCouponVoucher;
    final totalCoupons = cb.containsKey('total_coupons')
        ? parseNum(cb['total_coupons'])
        : (hasRev ? parseNum(rev['coupons']) : computedTotalCoupons);
    final revCoupons = hasRev ? parseNum(rev['coupons']) : totalCoupons;

    final hasComponentSales = hasRev &&
        (rev.containsKey('gross_sales') ||
            rev.containsKey('discount') ||
            rev.containsKey('coupons') ||
            rawCb != null);
    final revNetSales = hasComponentSales
        ? (revGrossSales - revDiscount - revCoupons)
        : (hasRev && rev.containsKey('net_sales')
            ? parseNum(rev['net_sales'])
            : netSales);
    final roundUp = hasRev && rev.containsKey('round_up')
        ? parseNum(rev['round_up'])
        : parseNum(summary['round_up']);
    final roundDown = hasRev && rev.containsKey('round_down')
        ? parseNum(rev['round_down'])
        : parseNum(summary['round_down']);
    final roundOff = hasRev && rev.containsKey('round_off')
        ? parseNum(rev['round_off'])
        : (summary.containsKey('round_off')
            ? parseNum(summary['round_off'])
            : (roundUp + roundDown));
    final revCredits = hasRev && rev.containsKey('credits')
        ? parseNum(rev['credits'])
        : (summary.containsKey('credits')
            ? parseNum(summary['credits'])
            : (summary.containsKey('total_credits_sales')
                ? parseNum(summary['total_credits_sales'])
                : creditsSales));
    final revPoints = hasRev && rev.containsKey('points')
        ? parseNum(rev['points'])
        : (summary.containsKey('points')
            ? parseNum(summary['points'])
            : (summary.containsKey('total_points_sales')
                ? parseNum(summary['total_points_sales'])
                : pointsSales));
    final revTotalCollection = (hasComponentSales ||
            (hasRev && (rev.containsKey('gst') || rev.containsKey('round_off'))) ||
            summary.containsKey('round_off'))
        ? (revNetSales + revGst + roundOff)
        : (hasRev && rev.containsKey('total_collection')
            ? parseNum(rev['total_collection'])
            : (summary.containsKey('total_collection')
                ? parseNum(summary['total_collection'])
                : (revNetSales + revGst + roundOff)));

    void addLabelAmountRow(
      String label,
      double amount, {
      bool bold = false,
      int indent = 0,
    }) {
      final prefix = indent > 0 ? (' ' * indent) : '';
      final amtStr = formatRs(amount);
      final maxLeft = width - amtStr.length - 1;
      final fullLeft = '$prefix$label';
      if (fullLeft.length <= maxLeft) {
        lines.add(
            ThermalReceiptLine(padLine(fullLeft, amtStr, width), bold: bold));
      } else {
        final wrapped =
            _wrapThermalText(label, (width - indent).clamp(8, width));
        for (var i = 0; i < wrapped.length - 1; i++) {
          lines.add(ThermalReceiptLine('$prefix${wrapped[i]}', bold: bold));
        }
        final lastLeft = '$prefix${wrapped.last}';
        if (lastLeft.length <= maxLeft) {
          lines.add(
              ThermalReceiptLine(padLine(lastLeft, amtStr, width), bold: bold));
        } else {
          lines.add(ThermalReceiptLine(lastLeft, bold: bold));
          lines.add(ThermalReceiptLine(amtStr.padLeft(width), bold: bold));
        }
      }
    }

    // A. DISCOUNT
    lines.addAll([
      ThermalReceiptLine(sep, isSeparator: true),
      const ThermalReceiptLine('--- DISCOUNT ---', bold: true),
      ThermalReceiptLine(padLine('DISCOUNT:', formatRs(revDiscount), width),
          bold: true),
    ]);

    // B. COUPONS
    lines.addAll([
      ThermalReceiptLine(sep, isSeparator: true),
      const ThermalReceiptLine('--- COUPONS ---', bold: true),
    ]);

    // 1. COUPON DISCOUNT
    lines.add(const ThermalReceiptLine('1. COUPON DISCOUNT', bold: true));
    for (final item in discountItems) {
      addLabelAmountRow(
        item['title']?.toString() ?? 'Coupon Discount',
        parseNum(item['amount']),
        indent: 2,
      );
    }
    addLabelAmountRow(
        width <= 32 ? 'Total Discount:' : 'Total Coupon Discount:',
        totalCouponDiscount,
        bold: true,
        indent: 2);

    // 2. COUPON PROMO CODE
    lines.add(const ThermalReceiptLine('2. COUPON PROMO CODE', bold: true));
    for (final item in promoItems) {
      addLabelAmountRow(
        item['title']?.toString() ?? 'Promo Code',
        parseNum(item['amount']),
        indent: 2,
      );
    }
    addLabelAmountRow(
        width <= 32 ? 'Total Promo Code:' : 'Total Coupon Promo Code:',
        totalCouponPromoCode,
        bold: true,
        indent: 2);

    // 3. COUPON VOUCHER
    lines.add(const ThermalReceiptLine('3. COUPON VOUCHER', bold: true));
    for (final item in voucherItems) {
      addLabelAmountRow(
        item['title']?.toString() ?? 'Voucher',
        parseNum(item['amount']),
        indent: 2,
      );
    }
    addLabelAmountRow(
        width <= 32 ? 'Total Voucher:' : 'Total Coupon Voucher:',
        totalCouponVoucher,
        bold: true,
        indent: 2);

    lines.add(ThermalReceiptLine(sep, isSeparator: true));
    lines.add(ThermalReceiptLine(
        padLine('TOTAL COUPONS:', formatRs(totalCoupons), width),
        bold: true));

    // C. CREDITS
    lines.addAll([
      ThermalReceiptLine(sep, isSeparator: true),
      const ThermalReceiptLine('--- CREDITS ---', bold: true),
      ThermalReceiptLine(
          padLine('TOTAL CREDITS:', formatRs(revCredits), width),
          bold: true),
    ]);

    // D. POINTS
    lines.addAll([
      ThermalReceiptLine(sep, isSeparator: true),
      const ThermalReceiptLine('--- POINTS ---', bold: true),
      ThermalReceiptLine(
          padLine('TOTAL POINTS:', formatRs(revPoints), width),
          bold: true),
    ]);

    // ROUND OFF SECTION
    lines.addAll([
      ThermalReceiptLine(sep, isSeparator: true),
      const ThermalReceiptLine('--- ROUND OFF ---', bold: true),
      ThermalReceiptLine(
          padLine('ROUND OFF:', roundOff == 0 ? formatRs(0) : (roundOff > 0 ? '+${formatRs(roundOff)}' : '-${formatRs(roundOff.abs())}'), width),
          bold: true),
      ThermalReceiptLine(padLine('ROUND UP:', formatRs(roundUp), width)),
      ThermalReceiptLine(padLine('ROUND DOWN:', roundDown == 0 ? formatRs(0) : '-${formatRs(roundDown.abs())}', width)),
    ]);

    // SALES SUMMARY (applies to Today's Report, Shift Z-Report, and Terminal Z-Report)
    lines.addAll([
      ThermalReceiptLine(sep, isSeparator: true),
      const ThermalReceiptLine('--- SALES SUMMARY ---', bold: true),
      ThermalReceiptLine(
          padLine('GROSS SALES:', formatRs(revGrossSales), width),
          bold: true),
      ThermalReceiptLine(padLine('DISCOUNT:', formatRs(revDiscount), width)),
      ThermalReceiptLine(padLine('COUPONS:', formatRs(revCoupons), width)),
      ThermalReceiptLine(padLine('CREDITS:', formatRs(revCredits), width)),
      ThermalReceiptLine(padLine('POINTS:', formatRs(revPoints), width)),
      ThermalReceiptLine(padLine('GST:', formatRs(revGst), width)),
    ]);
    // Multi-tax sub-rows under GST
    final revTb = rev['tax_breakdown'];
    final parsedTaxBreakdown = OrderTaxBreakdownItem.parseList(
      (revTb is List && revTb.isNotEmpty) ? revTb : summary['tax_breakdown'],
    );
    if (hasDetailedTaxBreakdown(parsedTaxBreakdown)) {
      for (final t in parsedTaxBreakdown) {
        lines.add(
          ThermalReceiptLine(
            padLine('  ${t.displayLabel}', formatRs(t.taxAmount), width),
          ),
        );
      }
    }
    lines.addAll([
      ThermalReceiptLine(
        padLine('Product Based Tax:', formatRs(revProductBasedTax), width),
      ),
      ThermalReceiptLine(sep, isSeparator: true),
      ThermalReceiptLine(
          padLine('NET SALES:', formatRs(revNetSales), width),
          bold: true),
      ThermalReceiptLine(
          padLine('TOTAL COLLECTION:', formatRs(revTotalCollection), width),
          bold: true),
    ]);
  } else {
    lines.addAll([
      ThermalReceiptLine(sep, isSeparator: true),
      const ThermalReceiptLine('--- SALES SUMMARY ---', bold: true),
      ThermalReceiptLine(padLine('Gross Sales:', formatRs(grossSales), width),
          bold: true),
      ThermalReceiptLine(
          padLine('Total Refunds:', formatRs(totalRefunds), width),
          bold: true),
      ThermalReceiptLine(padLine('Net Sales:', formatRs(netSales), width),
          bold: true),
      if (creditsSales > 0)
        ThermalReceiptLine(padLine('Credits Used:', formatRs(creditsSales), width)),
      if (pointsSales > 0)
        ThermalReceiptLine(padLine('Points Used:', formatRs(pointsSales), width)),
    ]);
  }

  final denoms = summary['denominations'];
  if (denoms is Map && denoms.isNotEmpty) {
    lines.addAll([
      ThermalReceiptLine(sep, isSeparator: true),
      const ThermalReceiptLine('--- DENOMINATION BREAKDOWN ---', bold: true),
    ]);
    denoms.forEach((key, count) {
      final cnt = int.tryParse(count.toString()) ?? 0;
      if (cnt > 0) {
        final dVal = double.tryParse(key.toString()) ?? 0;
        final subtotal = dVal * cnt;
        lines.add(ThermalReceiptLine(padLine('Rs $key x $cnt', formatRs(subtotal), width)));
      }
    });
  }

  if (summary['closing_notes'] != null && summary['closing_notes'].toString().trim().isNotEmpty) {
    lines.addAll([
      ThermalReceiptLine(sep, isSeparator: true),
      ThermalReceiptLine('Notes: ${summary['closing_notes']}'),
    ]);
  }

  lines.addAll([
    ThermalReceiptLine(sep, isSeparator: true),
    const ThermalReceiptLine(''),
    const ThermalReceiptLine(''),
    ThermalReceiptLine(padLine(
      width <= 32 ? 'Cashier Sign' : 'Cashier Signature',
      width <= 32 ? 'Manager Sign' : 'Manager Signature',
      width,
    )),
    ThermalReceiptLine(padLine(
      width <= 32 ? '____________' : '_________________',
      width <= 32 ? '____________' : '_________________',
      width,
    )),
  ]);

  return lines;
}

/// Builds the full End-of-Shift Z-Report thermal slip.
Uint8List buildShiftZReport({
  required String businessName,
  String? address,
  String? addrLine1,
  String? addrLine2,
  String? phoneNumber,
  required Map<String, dynamic> summary,
  String paperSize = PaperSize.mm80,
  bool includeDetailedRevenue = false,
  bool isTodaysReport = false,
  Uint8List? prebuiltLogoEscPos,
}) {
  return encodeThermalReceiptLines(
    buildShiftZReportLines(
      businessName: businessName,
      address: address,
      addrLine1: addrLine1,
      addrLine2: addrLine2,
      phoneNumber: phoneNumber,
      summary: summary,
      paperSize: paperSize,
      includeDetailedRevenue: includeDetailedRevenue,
      isTodaysReport: isTodaysReport,
    ),
    prebuiltLogoEscPos: prebuiltLogoEscPos,
    paperSize: paperSize,
  );
}

/// Extracts clean display title and indented variation attribute lines from a
/// Product/Category report product entry without duplicating parent/variation text.
({String title, List<String> variationLines}) _extractReportVariationMeta(
  Map<String, dynamic> prod,
) {
  final rawProductName = (prod['product_name']?.toString() ?? 'Product').trim();
  final rawParentName = prod['parent_product_name']?.toString().trim() ?? '';
  final rawVarLabel = prod['variation_label']?.toString().trim() ?? '';
  final rawOptions = prod['variation_options'];

  final variationLines = <String>[];
  if (rawOptions is List) {
    for (final entry in rawOptions.whereType<Map>()) {
      final attr = (entry['attribute_name'] ?? entry['name'] ?? '').toString().trim();
      final opt = (entry['option_name'] ?? entry['value'] ?? '').toString().trim();
      if (opt.isEmpty) continue;
      variationLines.add(attr.isNotEmpty ? '$attr: $opt' : opt);
    }
  }
  if (variationLines.isEmpty && rawVarLabel.isNotEmpty) {
    variationLines.add(rawVarLabel);
  }

  String title = rawParentName.isNotEmpty ? rawParentName : rawProductName;
  if (rawParentName.isEmpty && variationLines.isNotEmpty && rawVarLabel.isNotEmpty) {
    final suffix = '($rawVarLabel)';
    if (title.endsWith(suffix)) {
      title = title.substring(0, title.length - suffix.length).trim();
    }
  }
  return (title: title.isEmpty ? rawProductName : title, variationLines: variationLines);
}

/// Builds formatted lines for Product Report grouped by category.
List<ThermalReceiptLine> buildProductReportLines({
  required String businessName,
  String? address,
  String? addrLine1,
  String? addrLine2,
  String? phoneNumber,
  required String targetDate,
  required List<Map<String, dynamic>> categories,
  required Map<String, dynamic> summary,
  String paperSize = PaperSize.mm80,
  String? printedAt,
  bool showProductWithModifier = false,
}) {
  final width = charsPerLine[paperSize] ?? 48;
  final sep = '-' * width;
  final dSep = '=' * width;

  String formatRs(num? amt) => 'Rs ${(amt ?? 0).toDouble().toStringAsFixed(2)}';
  double parseNum(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    return double.tryParse(val.toString()) ?? 0.0;
  }

  int parseIntVal(dynamic val) {
    if (val == null) return 0;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString()) ?? 0;
  }

  final nowStr = printedAt ?? DateTime.now().toString().substring(0, 16);
  final totalProductSales = parseNum(summary['total_product_sales']);

  final lines = <ThermalReceiptLine>[
    if (businessName.trim().isNotEmpty)
      ThermalReceiptLine(businessName.trim(), align: ThermalLineAlign.center, bold: true),
    if (address != null && address.trim().isNotEmpty)
      ThermalReceiptLine(address.trim(), align: ThermalLineAlign.center),
    if (addrLine1 != null && addrLine1.trim().isNotEmpty && addrLine1.trim() != address?.trim())
      ThermalReceiptLine(addrLine1.trim(), align: ThermalLineAlign.center),
    if (addrLine2 != null && addrLine2.trim().isNotEmpty)
      ThermalReceiptLine(addrLine2.trim(), align: ThermalLineAlign.center),
    if (phoneNumber != null && phoneNumber.trim().isNotEmpty)
      ThermalReceiptLine('Tel: ${phoneNumber.trim()}', align: ThermalLineAlign.center),
    ThermalReceiptLine(dSep, align: ThermalLineAlign.center, isSeparator: true),
    const ThermalReceiptLine(
      'PRODUCT REPORT',
      align: ThermalLineAlign.center,
      bold: true,
      doubleSize: true,
    ),
    const ThermalReceiptLine(
      'CATEGORY & PRODUCT SALES SUMMARY',
      align: ThermalLineAlign.center,
      bold: true,
    ),
    ThermalReceiptLine(dSep, align: ThermalLineAlign.center, isSeparator: true),
    ThermalReceiptLine(padLine('Date:', targetDate, width)),
    ThermalReceiptLine(padLine('Printed At:', nowStr, width)),
    ThermalReceiptLine(dSep, isSeparator: true),
  ];

  if (categories.isEmpty) {
    lines.addAll([
      const ThermalReceiptLine(
        'No product sales recorded for this period.',
        align: ThermalLineAlign.center,
      ),
      ThermalReceiptLine(sep, isSeparator: true),
    ]);
  } else {
    // Column configuration based on paper width
    // 80mm (width >= 48): Qty: 4, RQty: 5, Price: 11, Item: 28 (total 48)
    // 58mm (width = 32):  Qty: 4, RQty: 5, Price: 9,  Item: 14 (total 32)
    const qtyWidth = 4;
    const rqtyWidth = 5;
    final priceWidth = width >= 48 ? 11 : 9;
    final itemWidth = width - qtyWidth - rqtyWidth - priceWidth;
    final emptyPrefix = ' ' * (qtyWidth + rqtyWidth);

    final tableHeader = 'Qty'.padRight(qtyWidth) +
        'RQty'.padRight(rqtyWidth) +
        'Item'.padRight(itemWidth) +
        'Price'.padLeft(priceWidth);

    for (var cIdx = 0; cIdx < categories.length; cIdx++) {
      final cat = categories[cIdx];
      final catName = cat['category_name']?.toString() ?? 'General';
      final rawProducts = cat['products'] as List? ?? [];
      final products = rawProducts
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      // Compute or retrieve category totals
      var catQtySold = parseNum(cat['total_qty']);
      var catRefundQty = parseIntVal(cat['total_refund_qty']);
      var catSubTotal = parseNum(cat['total_amount'] ?? cat['total_sales']);

      if (catQtySold == 0 && products.isNotEmpty) {
        for (final p in products) {
          catQtySold += parseNum(p['qty_sold']);
          catRefundQty += parseIntVal(p['refund_qty']);
          catSubTotal += parseNum(p['net_amount']);
        }
      }

      final qtyLabel = catQtySold == catQtySold.toInt()
          ? '${catQtySold.toInt()}'
          : catQtySold.toStringAsFixed(1);

      if (cIdx > 0) {
        lines.add(const ThermalReceiptLine(''));
      }

      // 1. Category Heading (e.g. "Sharing Dishes - 3")
      lines.add(ThermalReceiptLine('$catName - $qtyLabel', bold: true));
      lines.add(ThermalReceiptLine(sep, isSeparator: true));

      // 2. Column Headers
      lines.add(ThermalReceiptLine(tableHeader, bold: true));
      lines.add(ThermalReceiptLine(sep, isSeparator: true));

      // 3. Product Rows (with variation attribute lines when present)
      for (final prod in products) {
        final meta = _extractReportVariationMeta(prod);
        final prodName = meta.title;
        final qty = parseIntVal(prod['qty_sold']);
        final rqty = parseIntVal(prod['refund_qty']);
        final netAmount = parseNum(prod['net_amount']);

        final rawMods = prod['modifiers'];
        final mods = rawMods is List
            ? rawMods
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const <Map<String, dynamic>>[];

        double displayAmount = netAmount;
        if (showProductWithModifier && mods.isNotEmpty) {
          if (prod['base_net_amount'] != null) {
            displayAmount = parseNum(prod['base_net_amount']);
          } else {
            final modsTotal = mods.fold<double>(
              0.0,
              (sum, m) =>
                  sum + parseNum(m['net_amount'] ?? m['amount'] ?? m['total']),
            );
            displayAmount = (netAmount - modsTotal) > 0 ? (netAmount - modsTotal) : 0.0;
          }
        }

        final qtyStr = '$qty'.padRight(qtyWidth);
        final rqtyStr = '$rqty'.padRight(rqtyWidth);
        final priceStr = formatRs(displayAmount).padLeft(priceWidth);

        final wrappedItemLines = _wrapThermalText(prodName, itemWidth);
        if (needsUnicodeRaster(prodName)) {
          final previewItem = wrappedItemLines.isEmpty ? prodName : wrappedItemLines[0];
          lines.add(ThermalReceiptLine(
            qtyStr + rqtyStr + previewItem.padRight(itemWidth) + priceStr,
            reportColumns: ThermalReportRowColumns(
              qty: '$qty',
              rqty: '$rqty',
              item: prodName,
              price: formatRs(displayAmount),
            ),
          ));
        } else if (wrappedItemLines.isEmpty) {
          lines.add(ThermalReceiptLine(
            qtyStr + rqtyStr + ''.padRight(itemWidth) + priceStr,
          ));
        } else {
          lines.add(ThermalReceiptLine(
            qtyStr + rqtyStr + wrappedItemLines[0].padRight(itemWidth) + priceStr,
          ));
          for (var i = 1; i < wrappedItemLines.length; i++) {
            lines.add(ThermalReceiptLine(
              emptyPrefix +
                  wrappedItemLines[i].padRight(itemWidth) +
                  (' ' * priceWidth),
            ));
          }
        }

        // Variation attributes (e.g. "  - Size: M", "  - Colour: Red")
        if (meta.variationLines.isNotEmpty) {
          const varIndent = '  - ';
          final varTextWidth = (itemWidth - varIndent.length).clamp(6, itemWidth);
          for (final vLine in meta.variationLines) {
            final wrappedVar = _wrapThermalText(vLine, varTextWidth);
            for (var vi = 0; vi < wrappedVar.length; vi++) {
              final prefix = vi == 0 ? varIndent : '    ';
              lines.add(ThermalReceiptLine(
                emptyPrefix +
                    (prefix + wrappedVar[vi]).padRight(itemWidth) +
                    (' ' * priceWidth),
              ));
            }
          }
        }

        if (showProductWithModifier && mods.isNotEmpty) {
          final modIndent = '  > ';
          final modTextWidth = (itemWidth - modIndent.length).clamp(6, itemWidth);
          for (final mod in mods) {
            final modName =
                (mod['modifier_name'] ?? mod['name'] ?? 'Modifier').toString().trim();
            final modQty = parseIntVal(
              mod['qty_sold'] ?? mod['net_qty'] ?? mod['qty'],
            );
            final modAmount = parseNum(
              mod['net_amount'] ?? mod['amount'] ?? mod['total'],
            );

            final rawModQty = '$modQty';
            final modQtyStr = rawModQty.length >= qtyWidth
                ? '$rawModQty '
                : rawModQty.padRight(qtyWidth);
            final modRqtyStr = ' ' * rqtyWidth;
            final modPriceStr = formatRs(modAmount).padLeft(priceWidth);

            final wrappedModLines = _wrapThermalText(modName, modTextWidth);
            if (needsUnicodeRaster(modName)) {
              final previewMod = wrappedModLines.isEmpty ? modName : wrappedModLines[0];
              lines.add(ThermalReceiptLine(
                modQtyStr +
                    modRqtyStr +
                    (modIndent + previewMod).padRight(itemWidth) +
                    modPriceStr,
                reportColumns: ThermalReportRowColumns(
                  qty: rawModQty,
                  rqty: '',
                  item: '> $modName',
                  price: formatRs(modAmount),
                  isModifier: true,
                ),
              ));
            } else if (wrappedModLines.isEmpty) {
              lines.add(ThermalReceiptLine(
                modQtyStr +
                    modRqtyStr +
                    modIndent.padRight(itemWidth) +
                    modPriceStr,
              ));
            } else {
              lines.add(ThermalReceiptLine(
                modQtyStr +
                    modRqtyStr +
                    (modIndent + wrappedModLines[0]).padRight(itemWidth) +
                    modPriceStr,
              ));
              for (var i = 1; i < wrappedModLines.length; i++) {
                lines.add(ThermalReceiptLine(
                  emptyPrefix +
                      '    ${wrappedModLines[i]}'.padRight(itemWidth) +
                      (' ' * priceWidth),
                ));
              }
            }
          }
        }
      }

      // 4. Category Summary
      lines.add(ThermalReceiptLine(sep, isSeparator: true));
      lines.add(ThermalReceiptLine(
        padLine('Total Qty', catQtySold.toStringAsFixed(1), width),
      ));
      lines.add(ThermalReceiptLine(
        padLine('Total Return Qty', '$catRefundQty', width),
      ));
      lines.add(ThermalReceiptLine(
        padLine('Sub Total', formatRs(catSubTotal), width),
        bold: true,
      ));
      lines.add(ThermalReceiptLine(sep, isSeparator: true));
    }
  }

  // 5. Overall Report Summary
  final totalCategories = summary['total_categories'] ?? categories.length;
  final totalProducts = summary['total_products'] ?? 0;
  final totalQtySold = parseNum(summary['total_qty'] ?? summary['total_qty_sold']);
  final totalRefundQty = parseIntVal(summary['total_refund_qty']);
  final totalNetQty = parseNum(summary['total_net_qty']);

  lines.addAll([
    ThermalReceiptLine(dSep, isSeparator: true),
    const ThermalReceiptLine(
      'OVERALL PRODUCT SALES SUMMARY',
      align: ThermalLineAlign.center,
      bold: true,
    ),
    ThermalReceiptLine(dSep, isSeparator: true),
    ThermalReceiptLine(
      padLine('Total Categories:', '$totalCategories', width),
    ),
    ThermalReceiptLine(
      padLine('Total Products:', '$totalProducts', width),
    ),
    if (totalQtySold > 0)
      ThermalReceiptLine(
        padLine('Total Sold Qty:', totalQtySold.toStringAsFixed(1), width),
      ),
    if (totalRefundQty > 0)
      ThermalReceiptLine(
        padLine('Total Returned Qty:', '$totalRefundQty', width),
      ),
    if (totalNetQty > 0)
      ThermalReceiptLine(
        padLine('Total Net Qty:', totalNetQty.toStringAsFixed(1), width),
      ),
    ThermalReceiptLine(sep, isSeparator: true),
    ThermalReceiptLine(
      padLine(width <= 32 ? 'Total Sales:' : 'Total Product Sales:', formatRs(totalProductSales), width),
      bold: true,
    ),
    ThermalReceiptLine(dSep, isSeparator: true),
  ]);

  return lines;
}

/// Builds ESC/POS thermal print bytes for Product Report.
Uint8List buildProductReport({
  required String businessName,
  String? address,
  String? addrLine1,
  String? addrLine2,
  String? phoneNumber,
  required String targetDate,
  required List<Map<String, dynamic>> categories,
  required Map<String, dynamic> summary,
  String paperSize = PaperSize.mm80,
  String? printedAt,
  Uint8List? prebuiltLogoEscPos,
  bool showProductWithModifier = false,
}) {
  return encodeThermalReceiptLines(
    buildProductReportLines(
      businessName: businessName,
      address: address,
      addrLine1: addrLine1,
      addrLine2: addrLine2,
      phoneNumber: phoneNumber,
      targetDate: targetDate,
      categories: categories,
      summary: summary,
      paperSize: paperSize,
      printedAt: printedAt,
      showProductWithModifier: showProductWithModifier,
    ),
    prebuiltLogoEscPos: prebuiltLogoEscPos,
    paperSize: paperSize,
  );
}

/// Async variant of [buildProductReport] that rasterizes Tamil / mixed names.
Future<Uint8List> buildProductReportAsync({
  required String businessName,
  String? address,
  String? addrLine1,
  String? addrLine2,
  String? phoneNumber,
  required String targetDate,
  required List<Map<String, dynamic>> categories,
  required Map<String, dynamic> summary,
  String paperSize = PaperSize.mm80,
  String? printedAt,
  Uint8List? prebuiltLogoEscPos,
  bool showProductWithModifier = false,
}) {
  return encodeThermalReceiptLinesAsync(
    buildProductReportLines(
      businessName: businessName,
      address: address,
      addrLine1: addrLine1,
      addrLine2: addrLine2,
      phoneNumber: phoneNumber,
      targetDate: targetDate,
      categories: categories,
      summary: summary,
      paperSize: paperSize,
      printedAt: printedAt,
      showProductWithModifier: showProductWithModifier,
    ),
    prebuiltLogoEscPos: prebuiltLogoEscPos,
    paperSize: paperSize,
  );
}

/// Builds formatted lines for Category Report grouped by category, including
/// product variations, modifier details & prices, and combined product amounts
/// (base price + applicable modifier prices), with accurate category subtotals
/// and an overall report summary.
List<ThermalReceiptLine> buildCategoryReportLines({
  required String businessName,
  String? address,
  String? addrLine1,
  String? addrLine2,
  String? phoneNumber,
  required String targetDate,
  required List<Map<String, dynamic>> categories,
  required Map<String, dynamic> summary,
  String paperSize = PaperSize.mm80,
  String? printedAt,
}) {
  final width = charsPerLine[paperSize] ?? 48;
  final sep = '-' * width;
  final dSep = '=' * width;

  String formatRs(num? amt) => 'Rs ${(amt ?? 0).toDouble().toStringAsFixed(2)}';
  double parseNum(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    return double.tryParse(val.toString()) ?? 0.0;
  }

  int parseIntVal(dynamic val) {
    if (val == null) return 0;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString()) ?? 0;
  }

  final nowStr = printedAt ?? DateTime.now().toString().substring(0, 16);

  var totalQtySold = parseNum(summary['total_qty'] ?? summary['total_qty_sold']);
  var totalRefundQty = parseIntVal(summary['total_refund_qty']);
  var totalProductSales = parseNum(summary['total_product_sales'] ?? summary['subtotal'] ?? summary['total_sales']);

  if (totalQtySold == 0 && categories.isNotEmpty) {
    for (final cat in categories) {
      final rawProds = cat['products'] as List? ?? [];
      for (final p in rawProds.whereType<Map>()) {
        totalQtySold += parseNum(p['qty_sold']);
        totalRefundQty += parseIntVal(p['refund_qty']);
        totalProductSales += parseNum(p['net_amount']);
      }
    }
  }

  final lines = <ThermalReceiptLine>[
    if (businessName.trim().isNotEmpty)
      ThermalReceiptLine(businessName.trim(), align: ThermalLineAlign.center, bold: true),
    if (address != null && address.trim().isNotEmpty)
      ThermalReceiptLine(address.trim(), align: ThermalLineAlign.center),
    if (addrLine1 != null && addrLine1.trim().isNotEmpty && addrLine1.trim() != address?.trim())
      ThermalReceiptLine(addrLine1.trim(), align: ThermalLineAlign.center),
    if (addrLine2 != null && addrLine2.trim().isNotEmpty)
      ThermalReceiptLine(addrLine2.trim(), align: ThermalLineAlign.center),
    if (phoneNumber != null && phoneNumber.trim().isNotEmpty)
      ThermalReceiptLine('Tel: ${phoneNumber.trim()}', align: ThermalLineAlign.center),
    ThermalReceiptLine(dSep, align: ThermalLineAlign.center, isSeparator: true),
    const ThermalReceiptLine(
      'CATEGORY REPORT',
      align: ThermalLineAlign.center,
      bold: true,
      doubleSize: true,
    ),
    const ThermalReceiptLine(
      'CATEGORY SALES SUMMARY',
      align: ThermalLineAlign.center,
      bold: true,
    ),
    ThermalReceiptLine(dSep, align: ThermalLineAlign.center, isSeparator: true),
    ThermalReceiptLine(padLine('Date:', targetDate, width)),
    ThermalReceiptLine(padLine('Printed At:', nowStr, width)),
    ThermalReceiptLine(dSep, isSeparator: true),
  ];

  // Column configuration based on paper width
  // 80mm (width >= 48): Qty: 4, RQty: 5, Price: 11, Item: 28 (total 48)
  // 58mm (width = 32):  Qty: 4, RQty: 5, Price: 9,  Item: 14 (total 32)
  const qtyWidth = 4;
  const rqtyWidth = 5;
  final priceWidth = width >= 48 ? 11 : 9;
  final itemWidth = width - qtyWidth - rqtyWidth - priceWidth;
  final emptyPrefix = ' ' * (qtyWidth + rqtyWidth);

  final tableHeader = 'Qty'.padRight(qtyWidth) +
      'RQty'.padRight(rqtyWidth) +
      'Item'.padRight(itemWidth) +
      'Price'.padLeft(priceWidth);

  if (categories.isEmpty) {
    lines.addAll([
      ThermalReceiptLine(tableHeader, bold: true),
      ThermalReceiptLine(sep, isSeparator: true),
      const ThermalReceiptLine(
        'No category sales recorded for this period.',
        align: ThermalLineAlign.center,
      ),
      ThermalReceiptLine(sep, isSeparator: true),
    ]);
  } else {
    for (var cIdx = 0; cIdx < categories.length; cIdx++) {
      final cat = categories[cIdx];
      final catName = cat['category_name']?.toString() ?? 'General';
      final rawProducts = cat['products'] as List? ?? [];
      final products = rawProducts
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      var catQtySold = parseNum(cat['total_qty']);
      var catRefundQty = parseIntVal(cat['total_refund_qty']);
      var catSubTotal = parseNum(cat['total_amount'] ?? cat['total_sales']);

      if (catQtySold == 0 && products.isNotEmpty) {
        for (final p in products) {
          catQtySold += parseNum(p['qty_sold']);
          catRefundQty += parseIntVal(p['refund_qty']);
          catSubTotal += parseNum(p['net_amount']);
        }
      }

      final qtyLabel = catQtySold == catQtySold.toInt()
          ? '${catQtySold.toInt()}'
          : catQtySold.toStringAsFixed(1);

      if (cIdx > 0) {
        lines.add(const ThermalReceiptLine(''));
      }

      // 1. Category Heading (e.g. "Burgers - 3")
      lines.add(ThermalReceiptLine('$catName - $qtyLabel', bold: true));
      lines.add(ThermalReceiptLine(sep, isSeparator: true));
      lines.add(ThermalReceiptLine(tableHeader, bold: true));
      lines.add(ThermalReceiptLine(sep, isSeparator: true));

      // 2. Products with variations, modifiers, and combined base+modifier price
      for (final prod in products) {
        final meta = _extractReportVariationMeta(prod);
        final prodName = meta.title;
        final qty = parseIntVal(prod['qty_sold']);
        final rqty = parseIntVal(prod['refund_qty']);
        final netAmount = parseNum(prod['net_amount']);

        final rawMods = prod['modifiers'];
        final mods = rawMods is List
            ? rawMods
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const <Map<String, dynamic>>[];

        final modsTotal = mods.fold<double>(
          0.0,
          (sum, m) => sum + parseNum(m['net_amount'] ?? m['amount'] ?? m['total']),
        );
        final baseAmount = prod['base_net_amount'] != null
            ? parseNum(prod['base_net_amount'])
            : ((netAmount - modsTotal) > 0 ? (netAmount - modsTotal) : 0.0);
        final combinedAmount = mods.isNotEmpty
            ? (netAmount > 0 ? netAmount : (baseAmount + modsTotal))
            : netAmount;

        final qtyStr = '$qty'.padRight(qtyWidth);
        final rqtyStr = '$rqty'.padRight(rqtyWidth);
        final priceStr = formatRs(combinedAmount).padLeft(priceWidth);

        final wrappedItemLines = _wrapThermalText(prodName, itemWidth);
        if (needsUnicodeRaster(prodName)) {
          final previewItem = wrappedItemLines.isEmpty ? prodName : wrappedItemLines[0];
          lines.add(ThermalReceiptLine(
            qtyStr + rqtyStr + previewItem.padRight(itemWidth) + priceStr,
            reportColumns: ThermalReportRowColumns(
              qty: '$qty',
              rqty: '$rqty',
              item: prodName,
              price: formatRs(combinedAmount),
            ),
          ));
        } else if (wrappedItemLines.isEmpty) {
          lines.add(ThermalReceiptLine(
            qtyStr + rqtyStr + ''.padRight(itemWidth) + priceStr,
          ));
        } else {
          lines.add(ThermalReceiptLine(
            qtyStr + rqtyStr + wrappedItemLines[0].padRight(itemWidth) + priceStr,
          ));
          for (var i = 1; i < wrappedItemLines.length; i++) {
            lines.add(ThermalReceiptLine(
              emptyPrefix +
                  wrappedItemLines[i].padRight(itemWidth) +
                  (' ' * priceWidth),
            ));
          }
        }

        // Variation attributes (e.g. "  - Size: M", "  - Colour: Red")
        if (meta.variationLines.isNotEmpty) {
          const varIndent = '  - ';
          final varTextWidth = (itemWidth - varIndent.length).clamp(6, itemWidth);
          for (final vLine in meta.variationLines) {
            final wrappedVar = _wrapThermalText(vLine, varTextWidth);
            for (var vi = 0; vi < wrappedVar.length; vi++) {
              final prefix = vi == 0 ? varIndent : '    ';
              lines.add(ThermalReceiptLine(
                emptyPrefix +
                    (prefix + wrappedVar[vi]).padRight(itemWidth) +
                    (' ' * priceWidth),
              ));
            }
          }
        }

        // Base + Modifier breakdown when modifiers apply (combined total shown on product row)
        if (mods.isNotEmpty) {
          lines.add(ThermalReceiptLine(
            emptyPrefix +
                '  Base'.padRight(itemWidth) +
                formatRs(baseAmount).padLeft(priceWidth),
          ));
          const modIndent = '  > ';
          final modTextWidth = (itemWidth - modIndent.length).clamp(6, itemWidth);
          for (final mod in mods) {
            final modName =
                (mod['modifier_name'] ?? mod['name'] ?? 'Modifier').toString().trim();
            final modQty = parseIntVal(
              mod['qty_sold'] ?? mod['net_qty'] ?? mod['qty'],
            );
            final modAmount = parseNum(
              mod['net_amount'] ?? mod['amount'] ?? mod['total'],
            );

            final rawModQty = '$modQty';
            final modQtyStr = rawModQty.length >= qtyWidth
                ? '$rawModQty '
                : rawModQty.padRight(qtyWidth);
            final modRqtyStr = ' ' * rqtyWidth;
            final modPriceStr = formatRs(modAmount).padLeft(priceWidth);

            final wrappedModLines = _wrapThermalText(modName, modTextWidth);
            if (needsUnicodeRaster(modName)) {
              final previewMod = wrappedModLines.isEmpty ? modName : wrappedModLines[0];
              lines.add(ThermalReceiptLine(
                modQtyStr +
                    modRqtyStr +
                    (modIndent + previewMod).padRight(itemWidth) +
                    modPriceStr,
                reportColumns: ThermalReportRowColumns(
                  qty: rawModQty,
                  rqty: '',
                  item: '> $modName',
                  price: formatRs(modAmount),
                  isModifier: true,
                ),
              ));
            } else if (wrappedModLines.isEmpty) {
              lines.add(ThermalReceiptLine(
                modQtyStr +
                    modRqtyStr +
                    modIndent.padRight(itemWidth) +
                    modPriceStr,
              ));
            } else {
              lines.add(ThermalReceiptLine(
                modQtyStr +
                    modRqtyStr +
                    (modIndent + wrappedModLines[0]).padRight(itemWidth) +
                    modPriceStr,
              ));
              for (var i = 1; i < wrappedModLines.length; i++) {
                lines.add(ThermalReceiptLine(
                  emptyPrefix +
                      '    ${wrappedModLines[i]}'.padRight(itemWidth) +
                      (' ' * priceWidth),
                ));
              }
            }
          }
        }
      }

      // 3. Category Subtotal
      lines.add(ThermalReceiptLine(sep, isSeparator: true));
      lines.add(ThermalReceiptLine(
        padLine('Total Qty', catQtySold.toStringAsFixed(1), width),
      ));
      lines.add(ThermalReceiptLine(
        padLine('Total Return Qty', '$catRefundQty', width),
      ));
      final subPrefix = width <= 32 ? 'Sub Total' : 'Sub Total ($catName)';
      lines.add(ThermalReceiptLine(
        padLine(subPrefix, formatRs(catSubTotal), width),
        bold: true,
      ));
      lines.add(ThermalReceiptLine(sep, isSeparator: true));
    }
  }

  // Single overall summary at the bottom
  lines.add(ThermalReceiptLine(dSep, isSeparator: true));
  lines.add(ThermalReceiptLine(
    padLine('Total Qty', totalQtySold.toStringAsFixed(1), width),
  ));
  lines.add(ThermalReceiptLine(
    padLine('Total Return Qty', '$totalRefundQty', width),
  ));
  lines.add(ThermalReceiptLine(
    padLine('Sub Total', formatRs(totalProductSales), width),
    bold: true,
  ));
  lines.add(ThermalReceiptLine(dSep, isSeparator: true));

  return lines;
}

/// Builds ESC/POS thermal print bytes for Category Report.
Uint8List buildCategoryReport({
  required String businessName,
  String? address,
  String? addrLine1,
  String? addrLine2,
  String? phoneNumber,
  required String targetDate,
  required List<Map<String, dynamic>> categories,
  required Map<String, dynamic> summary,
  String paperSize = PaperSize.mm80,
  String? printedAt,
  Uint8List? prebuiltLogoEscPos,
}) {
  return encodeThermalReceiptLines(
    buildCategoryReportLines(
      businessName: businessName,
      address: address,
      addrLine1: addrLine1,
      addrLine2: addrLine2,
      phoneNumber: phoneNumber,
      targetDate: targetDate,
      categories: categories,
      summary: summary,
      paperSize: paperSize,
      printedAt: printedAt,
    ),
    prebuiltLogoEscPos: prebuiltLogoEscPos,
    paperSize: paperSize,
  );
}

/// Async variant of [buildCategoryReport] that rasterizes Tamil / mixed names.
Future<Uint8List> buildCategoryReportAsync({
  required String businessName,
  String? address,
  String? addrLine1,
  String? addrLine2,
  String? phoneNumber,
  required String targetDate,
  required List<Map<String, dynamic>> categories,
  required Map<String, dynamic> summary,
  String paperSize = PaperSize.mm80,
  String? printedAt,
  Uint8List? prebuiltLogoEscPos,
}) {
  return encodeThermalReceiptLinesAsync(
    buildCategoryReportLines(
      businessName: businessName,
      address: address,
      addrLine1: addrLine1,
      addrLine2: addrLine2,
      phoneNumber: phoneNumber,
      targetDate: targetDate,
      categories: categories,
      summary: summary,
      paperSize: paperSize,
      printedAt: printedAt,
    ),
    prebuiltLogoEscPos: prebuiltLogoEscPos,
    paperSize: paperSize,
  );
}

/// Builds formatted lines for Hourly Report (only hours with recorded sales).
List<ThermalReceiptLine> buildHourlyReportLines({
  required String businessName,
  String? address,
  String? addrLine1,
  String? addrLine2,
  String? phoneNumber,
  required String targetDate,
  required List<Map<String, dynamic>> hours,
  required Map<String, dynamic> summary,
  String paperSize = PaperSize.mm80,
  String? printedAt,
}) {
  final width = charsPerLine[paperSize] ?? 48;
  final sep = '-' * width;
  final dSep = '=' * width;

  String formatRs(num? amt) => 'Rs ${(amt ?? 0).toDouble().toStringAsFixed(2)}';
  double parseNum(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    return double.tryParse(val.toString()) ?? 0.0;
  }
  int parseIntVal(dynamic val) {
    if (val == null) return 0;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString()) ?? 0;
  }

  final nowStr = printedAt ?? DateTime.now().toString().substring(0, 16);

  final lines = <ThermalReceiptLine>[
    if (businessName.trim().isNotEmpty)
      ThermalReceiptLine(businessName.trim(), align: ThermalLineAlign.center, bold: true),
    if (address != null && address.trim().isNotEmpty)
      ThermalReceiptLine(address.trim(), align: ThermalLineAlign.center),
    if (addrLine1 != null && addrLine1.trim().isNotEmpty && addrLine1.trim() != address?.trim())
      ThermalReceiptLine(addrLine1.trim(), align: ThermalLineAlign.center),
    if (addrLine2 != null && addrLine2.trim().isNotEmpty)
      ThermalReceiptLine(addrLine2.trim(), align: ThermalLineAlign.center),
    if (phoneNumber != null && phoneNumber.trim().isNotEmpty)
      ThermalReceiptLine('Tel: ${phoneNumber.trim()}', align: ThermalLineAlign.center),
    ThermalReceiptLine(dSep, align: ThermalLineAlign.center, isSeparator: true),
    const ThermalReceiptLine(
      'HOURLY REPORT',
      align: ThermalLineAlign.center,
      bold: true,
      doubleSize: true,
    ),
    const ThermalReceiptLine(
      "TODAY'S HOURLY SALES BREAKDOWN",
      align: ThermalLineAlign.center,
      bold: true,
    ),
    ThermalReceiptLine(dSep, align: ThermalLineAlign.center, isSeparator: true),
    ThermalReceiptLine(padLine('Date:', targetDate, width)),
    ThermalReceiptLine(padLine('Active Hours:', '${hours.length}', width)),
    ThermalReceiptLine(padLine('Printed At:', nowStr, width)),
    ThermalReceiptLine(sep, isSeparator: true),
  ];

  if (hours.isEmpty) {
    lines.addAll([
      const ThermalReceiptLine(
        'No sales recorded for today.',
        align: ThermalLineAlign.center,
      ),
      ThermalReceiptLine(sep, isSeparator: true),
    ]);
  } else {
    for (final h in hours) {
      final label = h['label']?.toString() ?? '${h['hour']}:00';
      final orderCount = parseIntVal(h['order_count']);
      final grossSales = parseNum(h['gross_sales']);
      final gst = parseNum(h['gst']);
      final discount = parseNum(h['discount']);
      final coupon = parseNum(h['coupon']);
      final credits = parseNum(h['credits']);
      final points = parseNum(h['points']);
      final netSales = parseNum(h['net_sales']);

      lines.add(ThermalReceiptLine(
        padLine(label, '($orderCount ${orderCount == 1 ? 'order' : 'orders'})', width),
        bold: true,
      ));
      lines.add(ThermalReceiptLine(padLine('  Gross Sales:', formatRs(grossSales), width)));
      lines.add(ThermalReceiptLine(padLine('  GST:', formatRs(gst), width)));
      lines.add(ThermalReceiptLine(padLine('  Discount:', formatRs(discount), width)));
      lines.add(ThermalReceiptLine(padLine('  Coupon:', formatRs(coupon), width)));
      lines.add(ThermalReceiptLine(padLine('  Credits:', formatRs(credits), width)));
      lines.add(ThermalReceiptLine(padLine('  Points:', formatRs(points), width)));
      lines.add(ThermalReceiptLine(padLine('  Net Sales:', formatRs(netSales), width), bold: true));
      lines.add(ThermalReceiptLine(sep, isSeparator: true));
    }
  }

  final totalOrders = parseIntVal(summary['total_orders']);
  final totalGross = parseNum(summary['gross_sales']);
  final totalGst = parseNum(summary['gst']);
  final totalDiscount = parseNum(summary['discount']);
  final totalCoupon = parseNum(summary['coupon']);
  final totalCredits = parseNum(summary['credits'] ?? summary['total_credits']);
  final totalPoints = parseNum(summary['points'] ?? summary['total_points']);
  final totalNet = parseNum(summary['net_sales']);

  lines.addAll([
    ThermalReceiptLine(dSep, isSeparator: true),
    const ThermalReceiptLine('--- DAILY TOTALS ---', bold: true),
    ThermalReceiptLine(padLine('Total Orders:', '$totalOrders', width)),
    ThermalReceiptLine(padLine('Total Gross Sales:', formatRs(totalGross), width)),
    ThermalReceiptLine(padLine('Total GST:', formatRs(totalGst), width)),
    ThermalReceiptLine(padLine('Total Discount:', formatRs(totalDiscount), width)),
    ThermalReceiptLine(padLine('Total Coupon:', formatRs(totalCoupon), width)),
    ThermalReceiptLine(padLine('Total Credits:', formatRs(totalCredits), width)),
    ThermalReceiptLine(padLine('Total Points:', formatRs(totalPoints), width)),
    ThermalReceiptLine(padLine('Total Net Sales:', formatRs(totalNet), width), bold: true),
    ThermalReceiptLine(dSep, isSeparator: true),
  ]);

  return lines;
}

/// Builds ESC/POS thermal print bytes for Hourly Report.
Uint8List buildHourlyReport({
  required String businessName,
  String? address,
  String? addrLine1,
  String? addrLine2,
  String? phoneNumber,
  required String targetDate,
  required List<Map<String, dynamic>> hours,
  required Map<String, dynamic> summary,
  String paperSize = PaperSize.mm80,
  String? printedAt,
  Uint8List? prebuiltLogoEscPos,
}) {
  return encodeThermalReceiptLines(
    buildHourlyReportLines(
      businessName: businessName,
      address: address,
      addrLine1: addrLine1,
      addrLine2: addrLine2,
      phoneNumber: phoneNumber,
      targetDate: targetDate,
      hours: hours,
      summary: summary,
      paperSize: paperSize,
      printedAt: printedAt,
    ),
    prebuiltLogoEscPos: prebuiltLogoEscPos,
    paperSize: paperSize,
  );
}

/// Builds thermal print bytes for Daily Consolidated Cash Report across all shifts for a date.
Uint8List buildDailyConsolidatedReport({
  required String businessName,
  String? address,
  String? addrLine1,
  String? addrLine2,
  String? phoneNumber,
  required String targetDate,
  required Map<String, dynamic> summary,
  required List<dynamic> shifts,
  String paperSize = PaperSize.mm80,
  Uint8List? prebuiltLogoEscPos,
}) {
  final width = charsPerLine[paperSize] ?? 48;
  final sep = _bytes('${'-' * width}\n');
  final dSep = _bytes('${'=' * width}\n');

  String formatRs(num? amt) => 'Rs ${(amt ?? 0).toDouble().toStringAsFixed(2)}';
  double parseNum(dynamic val) {
    if (val == null) return 0.0;
    if (val is num) return val.toDouble();
    return double.tryParse(val.toString()) ?? 0.0;
  }
  double? parseNullableNum(dynamic val) {
    if (val == null) return null;
    if (val is num) return val.toDouble();
    return double.tryParse(val.toString());
  }

  final totalShifts = summary['total_shifts'] ?? shifts.length;
  final totalOpeningFloat = parseNum(summary['total_opening_float']);
  final totalCashIn = parseNum(summary['total_cash_in']);
  final totalCashOut = parseNum(summary['total_cash_out']);
  final totalCashSales = parseNum(summary['total_cash_sales']);
  final totalCashRefunds = parseNum(summary['total_cash_refunds']);
  final totalCardSales = parseNum(summary['total_card_sales']);
  final totalUpiSales = parseNum(summary['total_upi_sales']);
  final totalCreditsSales = parseNum(summary['total_credits_sales'] ?? summary['credits']);
  final totalPointsSales = parseNum(summary['total_points_sales'] ?? summary['points']);
  final totalOtherSales = parseNum(summary['total_other_sales']);
  final totalGrossSales = parseNullableNum(summary['total_gross_sales']) ??
      (totalCashSales + totalCardSales + totalUpiSales + totalCreditsSales + totalPointsSales + totalOtherSales);
  final totalAllRefunds =
      parseNullableNum(summary['total_refunds']) ?? totalCashRefunds;
  final totalNetSales = parseNullableNum(summary['total_net_sales']) ??
      (totalGrossSales - totalAllRefunds);
  final totalExpectedCash = parseNullableNum(summary['total_expected_cash']) ??
      (totalOpeningFloat +
          totalCashIn -
          totalCashOut +
          totalCashSales -
          totalCashRefunds);
  final totalActualCash = parseNum(summary['total_actual_cash']);
  final totalDiscrepancy = parseNum(summary['total_discrepancy']);
  final rawZRev = summary['z_report_revenue'];
  final zRev = rawZRev is Map
      ? Map<String, dynamic>.from(rawZRev)
      : <String, dynamic>{};
  final hasZRev = zRev.isNotEmpty;

  final dailyRoundUp = hasZRev && zRev.containsKey('round_up')
      ? parseNum(zRev['round_up'])
      : parseNum(summary['round_up']);
  final dailyRoundDown = hasZRev && zRev.containsKey('round_down')
      ? parseNum(zRev['round_down'])
      : parseNum(summary['round_down']);
  final dailyRoundOff = hasZRev && zRev.containsKey('round_off')
      ? parseNum(zRev['round_off'])
      : (summary.containsKey('round_off')
          ? parseNum(summary['round_off'])
          : (dailyRoundUp + dailyRoundDown));

  final hasZComponents = zRev.containsKey('gross_sales') ||
      zRev.containsKey('discount') ||
      zRev.containsKey('coupons');
  final revGross = hasZRev && zRev.containsKey('gross_sales')
      ? parseNum(zRev['gross_sales'])
      : totalGrossSales;
  final revDiscount = hasZRev ? parseNum(zRev['discount']) : 0.0;
  final revCoupons = hasZRev ? parseNum(zRev['coupons']) : 0.0;
  final revCredits = hasZRev && zRev.containsKey('credits')
      ? parseNum(zRev['credits'])
      : totalCreditsSales;
  final revPoints = hasZRev && zRev.containsKey('points')
      ? parseNum(zRev['points'])
      : totalPointsSales;
  final revGst = hasZRev ? parseNum(zRev['gst']) : 0.0;
  final dailyTbForProd = (zRev['tax_breakdown'] is List &&
          (zRev['tax_breakdown'] as List).isNotEmpty)
      ? zRev['tax_breakdown']
      : summary['tax_breakdown'];
  final revProductBasedTax = hasZRev && zRev.containsKey('product_based_tax')
      ? parseNum(zRev['product_based_tax'])
      : (summary.containsKey('product_based_tax')
          ? parseNum(summary['product_based_tax'])
          : OrderTaxBreakdownItem.parseList(dailyTbForProd)
              .where((t) => t.taxSource == 'product_wise')
              .fold<double>(0.0, (s, t) => s + t.taxAmount));

  final dailyNetSales = hasZComponents
      ? (revGross - revDiscount - revCoupons)
      : (hasZRev && zRev.containsKey('net_sales')
          ? parseNum(zRev['net_sales'])
          : (parseNullableNum(summary['net_sales']) ?? totalNetSales));
  final dailyTotalCollection = (hasZComponents ||
          (hasZRev && (zRev.containsKey('gst') || zRev.containsKey('round_off'))) ||
          summary.containsKey('round_off'))
      ? (dailyNetSales + revGst + dailyRoundOff)
      : (summary.containsKey('total_collection')
          ? parseNum(summary['total_collection'])
          : (dailyNetSales + revGst + dailyRoundOff));

  String discrepancyLabel = '[BALANCED]';
  if (totalDiscrepancy > 0.005) {
    discrepancyLabel = '[OVER +${formatRs(totalDiscrepancy)}]';
  } else if (totalDiscrepancy < -0.005) {
    discrepancyLabel = '[SHORT -${formatRs(totalDiscrepancy.abs())}]';
  }

  final is58 = paperSize == PaperSize.mm58;
  Uint8List bodyLine(String text) => _bytes('$text\n');

  final parts = <Uint8List>[
    _init,
    _setLeftMarginZero,
    _alignCenter,
    if (prebuiltLogoEscPos != null && prebuiltLogoEscPos.isNotEmpty) prebuiltLogoEscPos,
    if (businessName.trim().isNotEmpty) ...[
      _boldOn,
      _bytes('${businessName.trim()}\n'),
      _boldOff,
    ],
    if (address != null && address.trim().isNotEmpty) _bytes('${address.trim()}\n'),
    if (addrLine1 != null && addrLine1.trim().isNotEmpty && addrLine1.trim() != address?.trim()) _bytes('${addrLine1.trim()}\n'),
    if (addrLine2 != null && addrLine2.trim().isNotEmpty) _bytes('${addrLine2.trim()}\n'),
    if (phoneNumber != null && phoneNumber.trim().isNotEmpty) _bytes('Tel: ${phoneNumber.trim()}\n'),
    dSep,
    _boldOn,
    _headingSizeFor(paperSize),
    _bytes('DAILY CASH REPORT\n'),
    _sizeNormal,
    _bytes('CONSOLIDATED ALL SHIFTS\n'),
    _boldOff,
    dSep,
    _alignLeft,
    bodyLine(padLine('Business Date:', targetDate, width)),
    bodyLine(padLine('Total Shifts:', '$totalShifts', width)),
    bodyLine(padLine('Printed At:', DateTime.now().toString().substring(0, 16), width)),
    sep,
    _boldOn,
    bodyLine('--- CONSOLIDATED TOTALS ---'),
    _boldOff,
    bodyLine(padLine(is58 ? 'Opening Floats:' : 'Total Opening Floats:', formatRs(totalOpeningFloat), width)),
    bodyLine(padLine(is58 ? '(+) Cash In:' : '(+) Total Cash In:', formatRs(totalCashIn), width)),
    bodyLine(padLine(is58 ? '(-) Cash Out:' : '(-) Total Cash Out:', formatRs(totalCashOut), width)),
    bodyLine(padLine(is58 ? '(+) Cash Sales:' : '(+) Total Cash Sales:', formatRs(totalCashSales), width)),
    bodyLine(padLine(is58 ? '(-) Cash Refunds:' : '(-) Total Cash Refunds:', formatRs(totalCashRefunds), width)),
    sep,
    _boldOn,
    bodyLine(padLine('Net Expected Cash:', formatRs(totalExpectedCash), width)),
    bodyLine(padLine('Total Counted Cash:', formatRs(totalActualCash), width)),
    bodyLine(padLine('Net Discrepancy:', discrepancyLabel, width)),
    _boldOff,
    sep,
    _boldOn,
    bodyLine('--- DAILY SALES REVENUE ---'),
    _boldOff,
    if (totalCardSales > 0)
      bodyLine(padLine(is58 ? 'Card Sales:' : 'Total Card Sales:', formatRs(totalCardSales), width)),
    if (totalUpiSales > 0)
      bodyLine(padLine(is58 ? 'UPI / QR Sales:' : 'Total UPI / QR Sales:', formatRs(totalUpiSales), width)),
    if (totalCreditsSales > 0)
      bodyLine(padLine(is58 ? 'Credits Sales:' : 'Total Credits Sales:', formatRs(totalCreditsSales), width)),
    if (totalPointsSales > 0)
      bodyLine(padLine(is58 ? 'Points Sales:' : 'Total Points Sales:', formatRs(totalPointsSales), width)),
    if (totalOtherSales > 0)
      bodyLine(padLine(is58 ? 'Other Non-Cash:' : 'Total Other Non-Cash:', formatRs(totalOtherSales), width)),
    sep,
    _boldOn,
    bodyLine('--- ROUND OFF ---'),
    _boldOff,
    bodyLine(padLine('Round Off:', dailyRoundOff == 0 ? formatRs(0) : (dailyRoundOff > 0 ? '+${formatRs(dailyRoundOff)}' : '-${formatRs(dailyRoundOff.abs())}'), width)),
    bodyLine(padLine('Round Up:', formatRs(dailyRoundUp), width)),
    bodyLine(padLine('Round Down:', dailyRoundDown == 0 ? formatRs(0) : '-${formatRs(dailyRoundDown.abs())}', width)),
    sep,
    _boldOn,
    bodyLine('--- SALES SUMMARY ---'),
    _boldOff,
    bodyLine(padLine('Gross Sales:', formatRs(revGross), width)),
    if (hasZRev) ...[
      bodyLine(padLine('Discount:', formatRs(revDiscount), width)),
      bodyLine(padLine('Coupons:', formatRs(revCoupons), width)),
      bodyLine(padLine('Credits:', formatRs(revCredits), width)),
      bodyLine(padLine('Points:', formatRs(revPoints), width)),
      bodyLine(padLine('GST:', formatRs(revGst), width)),
    ] else ...[
      bodyLine(padLine('Total Refunds:', formatRs(totalAllRefunds), width)),
    ],
    sep,
    _boldOn,
    bodyLine(padLine('Net Sales:', formatRs(dailyNetSales), width)),
    bodyLine(padLine('Total Collection:', formatRs(dailyTotalCollection), width)),
    _boldOff,
  ];

  if (hasZRev) {
    // Insert multi-tax sub-rows under GST for daily consolidated
    final zRevTb = zRev['tax_breakdown'];
    final parsedDailyTaxBd = OrderTaxBreakdownItem.parseList(
      (zRevTb is List && zRevTb.isNotEmpty) ? zRevTb : summary['tax_breakdown'],
    );
    final gstLineBytes = bodyLine(padLine('GST:', formatRs(revGst), width));
    if (hasDetailedTaxBreakdown(parsedDailyTaxBd)) {
      // Find the GST line index to insert after it
      final gstIdx = parts.indexWhere(
        (b) => b.length == gstLineBytes.length &&
            Iterable<int>.generate(b.length).every((i) => b[i] == gstLineBytes[i]),
      );
      final insertIdx = gstIdx >= 0 ? gstIdx + 1 : parts.length;
      final subRows = <Uint8List>[
        for (final t in parsedDailyTaxBd)
          bodyLine(padLine('  ${t.displayLabel}', formatRs(t.taxAmount), width)),
        bodyLine(padLine('Product Based Tax:', formatRs(revProductBasedTax), width)),
      ];
      if (subRows.isNotEmpty) {
        parts.insertAll(insertIdx, subRows);
      }
    } else {
      final gstIdx = parts.indexWhere(
        (b) => b.length == gstLineBytes.length &&
            Iterable<int>.generate(b.length).every((i) => b[i] == gstLineBytes[i]),
      );
      if (gstIdx >= 0) {
        parts.insert(
          gstIdx + 1,
          bodyLine(padLine('Product Based Tax:', formatRs(revProductBasedTax), width)),
        );
      }
    }
  }

  if (shifts.isNotEmpty) {
    parts.addAll([
      sep,
      _boldOn,
      bodyLine('--- SHIFT SUMMARY BREAKDOWN ---'),
      _boldOff,
    ]);
    for (final s in shifts) {
      if (s is! Map) continue;
      final sNum = s['shift_number']?.toString() ?? '#';
      final sStatus = s['status']?.toString() ?? '';
      final exp = parseNum(s['expected_cash']);
      final act = parseNullableNum(s['actual_cash']);
      final disc = parseNullableNum(s['discrepancy']);

      String dText = sStatus == 'Open'
          ? '[ACTIVE]'
          : (disc != null && disc.abs() < 0.01
              ? 'BAL'
              : (disc != null && disc > 0
                  ? '+${formatRs(disc)}'
                  : '-${formatRs((disc ?? 0).abs())}'));
      parts.add(bodyLine(padLine('Shift $sNum ($sStatus):', dText, width)));
      parts.add(bodyLine(padLine('  Exp: ${formatRs(exp)}', 'Act: ${act != null ? formatRs(act) : "Pending"}', width)));
    }
  }

  parts.addAll([
    sep,
    _bytes('\n\n'),
    bodyLine(padLine(
      is58 ? 'Manager Sign' : 'Manager Signature',
      is58 ? 'Auditor Sign' : 'Auditor Signature',
      width,
    )),
    bodyLine(padLine(
      is58 ? '____________' : '_________________',
      is58 ? '____________' : '_________________',
      width,
    )),
    _feed,
    _cut,
  ]);

  return _concat(parts);
}
