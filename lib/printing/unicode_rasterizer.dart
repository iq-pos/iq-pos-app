// Renders Tamil and other non-ASCII Unicode text lines into crisp 1-bit
// monochrome ESC/POS `GS v 0` bit-images (or raw `MonoRasterImage` buffers
// for TSPL/ESC/POS label printers) using Flutter's `dart:ui` text engine
// (HarfBuzz shaping).
//
// Why this exists:
// Standard 58mm/80mm ESC/POS and TSPL thermal printers do not have built-in
// Tamil Unicode fonts — sending UTF-8 bytes produces garbled mojibake, and
// TSPL ASCII filters strip Tamil letters completely. Pure ASCII lines keep
// using native ESC/POS text commands so English-only receipts remain
// byte-for-byte identical and fast.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../constants/app_fonts.dart';
import 'logo_label_commands.dart' show MonoRasterImage;

const int _gs = 0x1d;

/// Printer head width in dots at standard 203 dpi, rounded to a multiple of 8.
int printerWidthDots(String paperSize) => paperSize == 'mm58' ? 384 : 576;

/// Printable dot width matched to the active ESC/POS font grid for
/// left-aligned / columnar lines:
/// - 80mm (`Font A`, 12×24 dots × 48 cols) → `576` dots
/// - 58mm (`Font A`, 12×24 dots × 32 cols) → `384` dots
double receiptRasterContentWidth(String paperSize) =>
    paperSize == 'mm58' ? 384.0 : 576.0;

/// Body font pixel size matched to native ESC/POS 203 dpi Font A width:
/// 80mm (`48` cols across `576` dots → `22px`) and
/// 58mm (`32` cols across `384` dots → `18px`, fits `Rs 999.99` in 9 cols).
double receiptRasterBodyFontSize(String paperSize) =>
    paperSize == 'mm58' ? 18.0 : 22.0;

/// Heading / KOT dish font pixel size matching double-height (58mm `GS ! 0x01`)
/// and double-size (80mm `GS ! 0x11`) native ESC/POS output.
double receiptRasterHeadingFontSize(String paperSize) =>
    paperSize == 'mm58' ? 30.0 : 34.0;

/// Matches characters outside printable ASCII and the common typographic
/// symbols already handled by existing ESC/POS formatting (`₹`, dashes,
/// curly quotes, bullet `•`). Notably matches all Tamil (`U+0B80–U+0BFF`)
/// and other Indic / non-Latin scripts.
final RegExp _nonAsciiScriptPattern = RegExp(
  r'[^\x00-\x7F\u2013\u2014\u2018\u2019\u201C\u201D\u2022\u20B9]',
);

/// Returns `true` when [text] contains Tamil or other non-Latin Unicode
/// characters that require bitmap rasterization on thermal printers.
bool needsUnicodeRaster(String text) {
  if (text.isEmpty) return false;
  return _nonAsciiScriptPattern.hasMatch(text);
}

/// Replaces `₹` with `Rs ` for consistent thermal receipt pricing while
/// leaving all Tamil/Unicode text intact.
String normalizeRasterCurrency(String text) => text.replaceAll('₹', 'Rs ');

TextStyle _buildRasterTextStyle({
  required double fontSize,
  required bool bold,
  double height = 1.2,
}) {
  return TextStyle(
    color: const Color(0xFF000000),
    fontSize: fontSize,
    // Regular (w400) picks NotoSansTamil-Regular.ttf instead of Medium/Bold so
    // Tamil glyphs match the exact stroke thickness of native ESC/POS ASCII.
    fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
    // Use monospace for ASCII digits/Latin so mixed rows match the receipt's
    // native ESC/POS font, falling back to bundled NotoSansTamil for Tamil.
    fontFamily: 'monospace',
    fontFamilyFallback: const [kTamilFontFamily, 'sans-serif'],
    height: height,
  );
}

/// Encodes a tightly cropped white-background canvas [picture] of size
/// `[widthPx] x [heightPx]` into a 1-bit monochrome [MonoRasterImage].
///
/// Uses luminance threshold (`< 168`) as the exact balance between solid
/// unbroken strokes (avoiding `150` dropouts) and crisp non-bloated weight
/// (avoiding `200` darkening on Tamil curves).
Future<MonoRasterImage?> _pictureToMonoRaster(
  ui.Picture picture, {
  required int widthPx,
  required int heightPx,
  bool blackIsOne = true,
  int topPad = 2,
  int bottomPad = 4,
  int threshold = 168,
}) async {
  final alignedWidth = ((widthPx + 7) ~/ 8) * 8;
  final clampedHeight = heightPx.clamp(1, 2000);
  ui.Image? image;
  try {
    image = await picture.toImage(alignedWidth, clampedHeight);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (byteData == null) return null;

    final rgba = byteData.buffer.asUint8List();
    final widthBytes = alignedWidth ~/ 8;

    // Trim empty white rows above and below the actual ink bounds so stacked
    // receipt lines keep tight, natural spacing.
    var firstInkY = -1;
    var lastInkY = -1;
    for (var y = 0; y < clampedHeight; y++) {
      final rowBase = y * alignedWidth * 4;
      var rowHasInk = false;
      for (var x = 0; x < alignedWidth; x++) {
        final offset = rowBase + x * 4;
        final a = rgba[offset + 3];
        if (a > 40) {
          final lum =
              0.299 * rgba[offset] + 0.587 * rgba[offset + 1] + 0.114 * rgba[offset + 2];
          if (lum < threshold) {
            rowHasInk = true;
            break;
          }
        }
      }
      if (rowHasInk) {
        if (firstInkY == -1) firstInkY = y;
        lastInkY = y;
      }
    }

    if (firstInkY == -1 || lastInkY == -1) return null;

    final cropStart = (firstInkY - topPad).clamp(0, clampedHeight - 1);
    final cropEnd = (lastInkY + bottomPad).clamp(cropStart, clampedHeight - 1);
    final outHeight = cropEnd - cropStart + 1;

    final out = Uint8List(widthBytes * outHeight);
    if (!blackIsOne) {
      // TSPL BITMAP: 1 = white paper, 0 = black dot.
      out.fillRange(0, out.length, 0xFF);
    }

    for (var outY = 0; outY < outHeight; outY++) {
      final srcY = cropStart + outY;
      final srcRowBase = srcY * alignedWidth * 4;
      final dstRowBase = outY * widthBytes;
      for (var x = 0; x < alignedWidth; x++) {
        final offset = srcRowBase + x * 4;
        final a = rgba[offset + 3];
        var isBlack = false;
        if (a > 40) {
          final lum =
              0.299 * rgba[offset] + 0.587 * rgba[offset + 1] + 0.114 * rgba[offset + 2];
          if (lum < threshold) {
            isBlack = true;
          }
        }
        if (isBlack) {
          final byteIdx = dstRowBase + (x >> 3);
          final bitMask = 1 << (7 - (x & 7));
          if (blackIsOne) {
            out[byteIdx] |= bitMask;
          } else {
            out[byteIdx] &= ~bitMask;
          }
        }
      }
    }

    return MonoRasterImage(
      sourceWidth: alignedWidth,
      sourceHeight: outHeight,
      width: alignedWidth,
      height: outHeight,
      widthBytes: widthBytes,
      bytes: out,
    );
  } finally {
    image?.dispose();
    picture.dispose();
  }
}

/// Wraps a [MonoRasterImage] into a `GS v 0` ESC/POS raster bit-image command.
///
/// Ends with a single `CR` (`0x0D`) byte so parsers like `escpresso` (which
/// suppress subsequent ASCII bytes after binary raster commands until `CR`/`LF`)
/// immediately print the next text or dashed separator line (`----`) without
/// inserting an extra blank line feed.
Uint8List monoRasterToEscPos(MonoRasterImage raster) {
  final xL = raster.widthBytes % 256;
  final xH = raster.widthBytes ~/ 256;
  final yL = raster.height % 256;
  final yH = raster.height ~/ 256;
  final header = Uint8List.fromList([_gs, 0x76, 0x30, 0x00, xL, xH, yL, yH]);
  final out = Uint8List(header.length + raster.bytes.length + 1);
  out.setRange(0, header.length, header);
  out.setRange(header.length, header.length + raster.bytes.length, raster.bytes);
  out[out.length - 1] = 0x0d; // CR: reset binary mode / column 0 without blank line
  return out;
}

/// Rasterizes a single (auto-wrapped) text line with mixed English + Tamil
/// shaping into an ESC/POS `GS v 0` command.
Future<Uint8List> rasterizeTextLineToEscPos(
  String text, {
  String paperSize = 'mm80',
  bool bold = false,
  bool doubleSize = false,
  bool center = false,
  double leftIndentPx = 0.0,
  double? fontSizeOverride,
  int bottomPad = 4,
}) async {
  final normalized = normalizeRasterCurrency(text);
  if (normalized.trim().isEmpty) return Uint8List(0);

  final widthPx = printerWidthDots(paperSize);
  final fontSize = fontSizeOverride ??
      (doubleSize
          ? receiptRasterHeadingFontSize(paperSize)
          : receiptRasterBodyFontSize(paperSize));

  final maxTextWidth = (widthPx - leftIndentPx).clamp(40.0, widthPx.toDouble());
  final painter = TextPainter(
    text: TextSpan(
      text: normalized,
      style: _buildRasterTextStyle(fontSize: fontSize, bold: bold),
    ),
    textAlign: center ? TextAlign.center : TextAlign.left,
    textDirection: ui.TextDirection.ltr,
  )..layout(minWidth: center ? maxTextWidth : 0, maxWidth: maxTextWidth);

  final canvasHeight = (painter.height + 16).ceil().clamp(16, 1800);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    ui.Rect.fromLTWH(0, 0, widthPx.toDouble(), canvasHeight.toDouble()),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, widthPx.toDouble(), canvasHeight.toDouble()),
    ui.Paint()..color = const Color(0xFFFFFFFF),
  );
  final dx = center ? ((widthPx - painter.width) / 2).clamp(0.0, widthPx.toDouble()) : leftIndentPx;
  painter.paint(canvas, ui.Offset(dx, 4));
  painter.dispose();

  final raster = await _pictureToMonoRaster(
    recorder.endRecording(),
    widthPx: widthPx,
    heightPx: canvasHeight,
    blackIsOne: true,
    topPad: 2,
    bottomPad: bottomPad,
  );
  if (raster == null || raster.bytes.isEmpty) return Uint8List(0);
  return monoRasterToEscPos(raster);
}

/// Rasterizes a 3-column receipt item row (`qty` | wrapped `name` | `price`)
/// onto a full-width canvas so mixed English + Tamil product names never
/// truncate mid-grapheme or misalign the price column.
Future<Uint8List> rasterizeItemRowToEscPos({
  required String qty,
  required String name,
  required String price,
  String paperSize = 'mm80',
  bool bold = false,
  String? extraLineBelowName,
}) async {
  final widthPx = printerWidthDots(paperSize);
  final fontSize = receiptRasterBodyFontSize(paperSize);
  final is58 = paperSize == 'mm58';

  // Exact column geometry matching native ESC/POS Font A ASCII rows:
  // - 80mm Font A: 48 cols × 11.6 dots across 576px canvas
  // - 58mm Font A: 32 cols × 12.0 dots across 384px full-width canvas.
  final double dotPerCol = is58 ? 12.0 : 11.6;
  const double edgeInset = 2.0;
  final int totalCols = is58 ? 32 : 48;
  final int priceCols = is58 ? 9 : ((totalCols * 0.25).floor() < 12 ? (totalCols * 0.25).floor() : 12);
  const int qtyCols = 5;
  final double contentRightX = widthPx.toDouble();
  final double qtyColWidth = qtyCols * dotPerCol;
  final double priceColWidth = (priceCols * dotPerCol).clamp(is58 ? 108.0 : 118.0, contentRightX * 0.4);
  final double nameColX = qtyColWidth - 2.0;
  final double nameColWidth =
      (contentRightX - nameColX - priceColWidth - (is58 ? 6.0 : dotPerCol)).clamp(80.0, contentRightX);

  final style = _buildRasterTextStyle(fontSize: fontSize, bold: bold, height: 1.24);
  final qtyPainter = TextPainter(
    text: TextSpan(text: normalizeRasterCurrency(qty), style: style),
    textDirection: ui.TextDirection.ltr,
  )..layout(maxWidth: qtyColWidth);

  final nameText = extraLineBelowName != null && extraLineBelowName.isNotEmpty
      ? '${normalizeRasterCurrency(name)}\n$extraLineBelowName'
      : normalizeRasterCurrency(name);
  final namePainter = TextPainter(
    text: TextSpan(text: nameText, style: style),
    textDirection: ui.TextDirection.ltr,
  )..layout(maxWidth: nameColWidth);

  final pricePainter = TextPainter(
    text: TextSpan(text: normalizeRasterCurrency(price), style: style),
    textAlign: TextAlign.right,
    maxLines: 1,
    textDirection: ui.TextDirection.ltr,
  )..layout(minWidth: priceColWidth, maxWidth: priceColWidth);

  final contentHeight = [
    qtyPainter.height,
    namePainter.height,
    pricePainter.height,
  ].reduce((a, b) => a > b ? a : b);
  final canvasHeight = (contentHeight + 16).ceil().clamp(20, 1200);

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    ui.Rect.fromLTWH(0, 0, widthPx.toDouble(), canvasHeight.toDouble()),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, widthPx.toDouble(), canvasHeight.toDouble()),
    ui.Paint()..color = const Color(0xFFFFFFFF),
  );

  qtyPainter.paint(canvas, ui.Offset(edgeInset, 4));
  namePainter.paint(canvas, ui.Offset(nameColX, 4));
  pricePainter.paint(canvas, ui.Offset(contentRightX - priceColWidth - edgeInset, 4));

  qtyPainter.dispose();
  namePainter.dispose();
  pricePainter.dispose();

  final raster = await _pictureToMonoRaster(
    recorder.endRecording(),
    widthPx: widthPx,
    heightPx: canvasHeight,
    blackIsOne: true,
    topPad: 2,
    bottomPad: 4,
  );
  if (raster == null || raster.bytes.isEmpty) return Uint8List(0);
  return monoRasterToEscPos(raster);
}

/// Rasterizes a 4-column thermal report row (`qty` | `rqty` | `item` | `price`)
/// matching Product Report and Category Report headers so Tamil / mixed product
/// and modifier names never push the right-aligned `Price` onto a second line.
Future<Uint8List> rasterizeReportRowToEscPos({
  required String qty,
  required String rqty,
  required String item,
  required String price,
  String paperSize = 'mm80',
  bool bold = false,
  double itemIndentPx = 0.0,
}) async {
  final widthPx = printerWidthDots(paperSize);
  final fontSize = receiptRasterBodyFontSize(paperSize);
  final is58 = paperSize == 'mm58';

  final double dotPerCol = is58 ? 12.0 : 11.6;
  const double edgeInset = 2.0;
  final double contentRightX = widthPx.toDouble();
  const int qtyCols = 4;
  const int rqtyCols = 5;
  final int priceCols = is58 ? 9 : 11;

  const double qtyColX = edgeInset;
  final double qtyColWidth = qtyCols * dotPerCol;
  final double rqtyColX = qtyColX + qtyColWidth;
  final double rqtyColWidth = rqtyCols * dotPerCol;
  final double priceColWidth =
      (priceCols * dotPerCol).clamp(is58 ? 108.0 : 118.0, contentRightX * 0.36);
  final double priceColX = contentRightX - priceColWidth - edgeInset;
  final double itemColX = rqtyColX + rqtyColWidth + itemIndentPx;
  final double itemColWidth = (priceColX - itemColX - 4.0).clamp(60.0, contentRightX);

  final style = _buildRasterTextStyle(fontSize: fontSize, bold: bold, height: 1.24);

  final qtyPainter = TextPainter(
    text: TextSpan(text: normalizeRasterCurrency(qty), style: style),
    maxLines: 1,
    textDirection: ui.TextDirection.ltr,
  )..layout(maxWidth: qtyColWidth);

  final rqtyPainter = TextPainter(
    text: TextSpan(text: normalizeRasterCurrency(rqty), style: style),
    maxLines: 1,
    textDirection: ui.TextDirection.ltr,
  )..layout(maxWidth: rqtyColWidth);

  final itemPainter = TextPainter(
    text: TextSpan(text: normalizeRasterCurrency(item), style: style),
    textDirection: ui.TextDirection.ltr,
  )..layout(maxWidth: itemColWidth);

  final pricePainter = TextPainter(
    text: TextSpan(text: normalizeRasterCurrency(price), style: style),
    textAlign: TextAlign.right,
    maxLines: 1,
    textDirection: ui.TextDirection.ltr,
  )..layout(minWidth: priceColWidth, maxWidth: priceColWidth);

  final contentHeight = [
    qtyPainter.height,
    rqtyPainter.height,
    itemPainter.height,
    pricePainter.height,
  ].reduce((a, b) => a > b ? a : b);
  final canvasHeight = (contentHeight + 16).ceil().clamp(20, 1200);

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    ui.Rect.fromLTWH(0, 0, widthPx.toDouble(), canvasHeight.toDouble()),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, widthPx.toDouble(), canvasHeight.toDouble()),
    ui.Paint()..color = const Color(0xFFFFFFFF),
  );

  qtyPainter.paint(canvas, ui.Offset(qtyColX, 4));
  rqtyPainter.paint(canvas, ui.Offset(rqtyColX, 4));
  itemPainter.paint(canvas, ui.Offset(itemColX, 4));
  pricePainter.paint(canvas, ui.Offset(priceColX, 4));

  qtyPainter.dispose();
  rqtyPainter.dispose();
  itemPainter.dispose();
  pricePainter.dispose();

  final raster = await _pictureToMonoRaster(
    recorder.endRecording(),
    widthPx: widthPx,
    heightPx: canvasHeight,
    blackIsOne: true,
    topPad: 2,
    bottomPad: 4,
  );
  if (raster == null || raster.bytes.isEmpty) return Uint8List(0);
  return monoRasterToEscPos(raster);
}

/// Rasterizes a 2-column left/right row (e.g., coupon name + discount,
/// category subtotal, customer line) with wrapping on the left column so
/// mixed English + Tamil labels never collide with right-aligned values.
Future<Uint8List> rasterizePadLineToEscPos(
  String left,
  String right, {
  String paperSize = 'mm80',
  bool bold = false,
  bool doubleSize = false,
}) async {
  final widthPx = printerWidthDots(paperSize);
  final contentWidth = receiptRasterContentWidth(paperSize);
  final fontSize = doubleSize
      ? receiptRasterHeadingFontSize(paperSize)
      : receiptRasterBodyFontSize(paperSize);
  final style = _buildRasterTextStyle(fontSize: fontSize, bold: bold, height: 1.24);

  final normRight = normalizeRasterCurrency(right);
  final normLeft = normalizeRasterCurrency(left);

  final rightPainter = TextPainter(
    text: TextSpan(text: normRight, style: style),
    textAlign: TextAlign.right,
    textDirection: ui.TextDirection.ltr,
  )..layout(maxWidth: contentWidth * 0.45);

  const colGap = 6.0;
  final leftMaxWidth =
      (contentWidth - rightPainter.width - colGap).clamp(60.0, contentWidth);
  final leftPainter = TextPainter(
    text: TextSpan(text: normLeft, style: style),
    textDirection: ui.TextDirection.ltr,
  )..layout(maxWidth: leftMaxWidth);

  final contentHeight = leftPainter.height > rightPainter.height
      ? leftPainter.height
      : rightPainter.height;
  final canvasHeight = (contentHeight + 16).ceil().clamp(20, 1200);

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    ui.Rect.fromLTWH(0, 0, widthPx.toDouble(), canvasHeight.toDouble()),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, widthPx.toDouble(), canvasHeight.toDouble()),
    ui.Paint()..color = const Color(0xFFFFFFFF),
  );

  leftPainter.paint(canvas, const ui.Offset(0, 4));
  rightPainter.paint(canvas, ui.Offset(contentWidth - rightPainter.width, 4));

  leftPainter.dispose();
  rightPainter.dispose();

  final raster = await _pictureToMonoRaster(
    recorder.endRecording(),
    widthPx: widthPx,
    heightPx: canvasHeight,
    blackIsOne: true,
    topPad: 2,
    bottomPad: 4,
  );
  if (raster == null || raster.bytes.isEmpty) return Uint8List(0);
  return monoRasterToEscPos(raster);
}

/// Rasterizes one or more lines of Tamil / mixed text for label printers
/// (`BITMAP` for TSPL with `blackIsOne: false`, or `GS v 0` for ESC/POS with
/// `blackIsOne: true`).
Future<MonoRasterImage?> rasterizeTextBlockToMono({
  required List<String> lines,
  required int widthPx,
  double fontSize = 20.0,
  bool bold = false,
  bool center = false,
  bool blackIsOne = false,
  double lineGapPx = 2.0,
  int maxLines = 6,
}) async {
  final cleanLines = lines
      .map((l) => normalizeRasterCurrency(l).trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (cleanLines.isEmpty || widthPx <= 0) return null;

  final alignedWidth = ((widthPx + 7) ~/ 8) * 8;
  final style = _buildRasterTextStyle(fontSize: fontSize, bold: bold, height: 1.2);
  final painters = <TextPainter>[];
  var totalHeight = 4.0;
  for (var i = 0; i < cleanLines.length && i < maxLines; i++) {
    final p = TextPainter(
      text: TextSpan(text: cleanLines[i], style: style),
      textAlign: center ? TextAlign.center : TextAlign.left,
      maxLines: 2,
      ellipsis: '…',
      textDirection: ui.TextDirection.ltr,
    )..layout(minWidth: center ? alignedWidth.toDouble() : 0, maxWidth: alignedWidth.toDouble());
    painters.add(p);
    totalHeight += p.height + (i > 0 ? lineGapPx : 0);
  }
  if (painters.isEmpty) return null;

  final canvasHeight = (totalHeight + 8).ceil().clamp(12, 600);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    ui.Rect.fromLTWH(0, 0, alignedWidth.toDouble(), canvasHeight.toDouble()),
  );
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, alignedWidth.toDouble(), canvasHeight.toDouble()),
    ui.Paint()..color = const Color(0xFFFFFFFF),
  );

  var y = 4.0;
  for (var i = 0; i < painters.length; i++) {
    final p = painters[i];
    final dx = center ? ((alignedWidth - p.width) / 2).clamp(0.0, alignedWidth.toDouble()) : 0.0;
    p.paint(canvas, ui.Offset(dx, y));
    y += p.height + lineGapPx;
    p.dispose();
  }

  return _pictureToMonoRaster(
    recorder.endRecording(),
    widthPx: alignedWidth,
    heightPx: canvasHeight,
    blackIsOne: blackIsOne,
    topPad: 1,
    bottomPad: 2,
  );
}
