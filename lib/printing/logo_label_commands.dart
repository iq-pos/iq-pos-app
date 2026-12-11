import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../services/label_logo_service.dart';
import 'label_printer_commands.dart';

// ══════════════════════════════════════════════════════
//  INDEPENDENT LOGO & TEXT LABEL BUILDER
//
//  Produces sticker payloads for USB Label Printers featuring:
//  - Optional header text aligned Left / Center / Right at the top
//  - Uploaded logo horizontally centered below the text, preserving aspect ratio
//
//  Deliberately separate from `label_printer_commands.dart` product/barcode
//  templates so existing label printing and barcode export remain untouched.
// ══════════════════════════════════════════════════════

const int _esc = 0x1b;
const int _gs = 0x1d;

/// Aspect-ratio-preserving monochrome raster ready for TSPL `BITMAP` or ESC/POS `GS v 0`.
class MonoRasterImage {
  final int sourceWidth;
  final int sourceHeight;
  final int width;
  final int height;
  final int widthBytes;
  final Uint8List bytes;

  const MonoRasterImage({
    required this.sourceWidth,
    required this.sourceHeight,
    required this.width,
    required this.height,
    required this.widthBytes,
    required this.bytes,
  });
}

/// Computes target `(width, height)` fitting inside `[maxWidth] × [maxHeight]`
/// while preserving the image's exact original aspect ratio.
({int width, int height}) computeAspectFitSize({
  required int srcWidth,
  required int srcHeight,
  required int maxWidth,
  required int maxHeight,
}) {
  if (srcWidth <= 0 || srcHeight <= 0 || maxWidth <= 0 || maxHeight <= 0) {
    return (width: 0, height: 0);
  }
  final scale = math.min(maxWidth / srcWidth, maxHeight / srcHeight);
  final dstW = math.max(1, (srcWidth * scale).round()).clamp(1, maxWidth);
  final dstH = math.max(1, (srcHeight * scale).round()).clamp(1, maxHeight);
  return (width: dstW, height: dstH);
}

/// Computes TSPL dot X-coordinate for a single text line under [alignment].
int computeAlignedTextX({
  required String text,
  required int charWidthDots,
  required int labelWidthDots,
  required int leftInset,
  required int rightSafeEdge,
  required LogoTextAlignment alignment,
}) {
  final linePx = text.length * charWidthDots;
  final maxStartX = (rightSafeEdge - charWidthDots).clamp(leftInset, rightSafeEdge);
  return switch (alignment) {
    LogoTextAlignment.left => leftInset,
    LogoTextAlignment.center =>
      ((labelWidthDots - linePx) ~/ 2).clamp(leftInset, maxStartX),
    LogoTextAlignment.right =>
      (rightSafeEdge - linePx).clamp(leftInset, maxStartX),
  };
}

/// Decodes and rasterizes [imageBytes] into 1-bit monochrome bytes maintaining
/// its original aspect ratio.
///
/// - For ESC/POS (`GS v 0`), pass `blackIsOne: true` (`1 = black dot`, `0 = white`).
/// - For TSPL (`BITMAP`), pass `blackIsOne: false` (`0 = black dot`, `1 = white`).
Future<MonoRasterImage?> rasterizeLogoMaintainAspect(
  Uint8List imageBytes, {
  required int maxWidth,
  required int maxHeight,
  required bool blackIsOne,
}) async {
  if (imageBytes.isEmpty || maxWidth <= 0 || maxHeight <= 0) return null;

  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;

  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(imageBytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final srcW = descriptor.width;
    final srcH = descriptor.height;
    final fitted = computeAspectFitSize(
      srcWidth: srcW,
      srcHeight: srcH,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
    );
    if (fitted.width <= 0 || fitted.height <= 0) return null;

    codec = await descriptor.instantiateCodec(
      targetWidth: fitted.width,
      targetHeight: fitted.height,
    );
    final frame = await codec.getNextFrame();
    image = frame.image;
    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (byteData == null) return null;

    final rgba = byteData.buffer.asUint8List();
    final dstW = fitted.width;
    final dstH = fitted.height;
    final widthBytes = (dstW + 7) ~/ 8;
    final packed = Uint8List(widthBytes * dstH);
    if (!blackIsOne) {
      // TSPL BITMAP: 1 = blank white paper (leave unused right edge bits white).
      packed.fillRange(0, packed.length, 0xFF);
    }

    for (var y = 0; y < dstH; y++) {
      for (var x = 0; x < dstW; x++) {
        final off = (y * dstW + x) * 4;
        final a = rgba[off + 3];
        // Composite pixel over white paper so semi-transparent PNG edges behave cleanly.
        final invA = 255 - a;
        final r = ((rgba[off] * a) + (255 * invA)) ~/ 255;
        final g = ((rgba[off + 1] * a) + (255 * invA)) ~/ 255;
        final b = ((rgba[off + 2] * a) + (255 * invA)) ~/ 255;
        final luminance = 0.299 * r + 0.587 * g + 0.114 * b;
        final isBlack = a > 50 && luminance < 160;

        if (isBlack) {
          final byteIdx = y * widthBytes + (x >> 3);
          final bitMask = 1 << (7 - (x & 7));
          if (blackIsOne) {
            packed[byteIdx] |= bitMask;
          } else {
            packed[byteIdx] &= ~bitMask;
          }
        }
      }
    }

    return MonoRasterImage(
      sourceWidth: srcW,
      sourceHeight: srcH,
      width: dstW,
      height: dstH,
      widthBytes: widthBytes,
      bytes: packed,
    );
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// Encodes a Logo & Text sticker using the configured label protocol (`tspl` or `escpos`)
/// and dimensions `[widthMm] × [heightMm]`.
Future<Uint8List> buildLogoAndTextLabelBytes({
  required Uint8List logoBytes,
  String topText = '',
  LogoTextAlignment alignment = LogoTextAlignment.center,
  String protocol = UsbLabelProtocol.tspl,
  int widthMm = 40,
  int heightMm = 30,
  Future<MonoRasterImage?> Function(
    Uint8List bytes, {
    required int maxWidth,
    required int maxHeight,
    required bool blackIsOne,
  })? rasterizerOverride,
}) async {
  if (logoBytes.isEmpty) return Uint8List(0);
  if (UsbLabelProtocol.normalize(protocol) == UsbLabelProtocol.escpos) {
    return buildLogoAndTextEscPosBuffer(
      logoBytes: logoBytes,
      topText: topText,
      alignment: alignment,
      rasterizerOverride: rasterizerOverride,
    );
  }
  return buildLogoAndTextTsplBuffer(
    logoBytes: logoBytes,
    topText: topText,
    alignment: alignment,
    widthMm: widthMm,
    heightMm: heightMm,
    rasterizerOverride: rasterizerOverride,
  );
}

/// Builds a TSPL2 sticker command stream with optional aligned header text at the
/// top and the aspect-ratio-preserved logo horizontally centered below it.
Future<Uint8List> buildLogoAndTextTsplBuffer({
  required Uint8List logoBytes,
  String topText = '',
  LogoTextAlignment alignment = LogoTextAlignment.center,
  int widthMm = 40,
  int heightMm = 30,
  Future<MonoRasterImage?> Function(
    Uint8List bytes, {
    required int maxWidth,
    required int maxHeight,
    required bool blackIsOne,
  })? rasterizerOverride,
}) async {
  if (logoBytes.isEmpty) return Uint8List(0);

  final effectiveW = widthMm > 0 ? widthMm : 40;
  final effectiveH = heightMm > 0 ? heightMm : 30;
  final wDots = effectiveW * labelDotsPerMm;
  final hDots = effectiveH * labelDotsPerMm;

  const int leftInset = 12;
  const int topMargin = 10;
  const int bottomMargin = 10;
  const int charWidthDots = 12; // TSPL Font "2" (12×20 dots)
  final int rightSafeEdge = (wDots - 12).clamp(leftInset + 48, wDots - 4);
  final int usableWidth = (rightSafeEdge - leftInset).clamp(48, wDots);
  final int maxCharsPerLine = (usableWidth ~/ charWidthDots).clamp(8, 48);

  final sanitizedText = _sanitizeTspl(topText);
  final textLines = sanitizedText.isEmpty
      ? const <String>[]
      : _wrapText(sanitizedText, maxCharsPerLine, maxLines: 2);

  final chunks = <Uint8List>[
    _ascii(
      'SIZE $effectiveW mm,$effectiveH mm\r\n'
      'GAP 2 mm,0 mm\r\n'
      'DIRECTION 1\r\n'
      'REFERENCE 0,0\r\n'
      'SET TEAR ON\r\n'
      'CLS\r\n',
    ),
  ];

  var cursorY = topMargin;
  for (final line in textLines) {
    final textX = computeAlignedTextX(
      text: line,
      charWidthDots: charWidthDots,
      labelWidthDots: wDots,
      leftInset: leftInset,
      rightSafeEdge: rightSafeEdge,
      alignment: alignment,
    );
    chunks.add(_ascii('TEXT $textX,$cursorY,"2",0,1,1,"$line"\r\n'));
    cursorY += 22;
  }

  if (textLines.isNotEmpty) {
    cursorY += 6;
  }

  final maxLogoWidth = (wDots - 24).clamp(32, wDots);
  final availLogoHeight = (hDots - cursorY - bottomMargin).clamp(24, hDots);
  final rasterize = rasterizerOverride ?? rasterizeLogoMaintainAspect;
  final raster = await rasterize(
    logoBytes,
    maxWidth: maxLogoWidth,
    maxHeight: availLogoHeight,
    blackIsOne: false,
  );
  if (raster == null || raster.bytes.isEmpty) return Uint8List(0);

  final logoX = ((wDots - raster.width) ~/ 2).clamp(0, wDots - raster.width);
  final logoY = (cursorY + ((availLogoHeight - raster.height) ~/ 2))
      .clamp(cursorY, (hDots - raster.height - 2).clamp(cursorY, hDots));

  chunks.add(
    _ascii('BITMAP $logoX,$logoY,${raster.widthBytes},${raster.height},0,'),
  );
  chunks.add(raster.bytes);
  chunks.add(_ascii('\r\nPRINT 1,1\r\n'));

  return _concat(chunks);
}

/// Builds an ESC/POS sticker block with optional aligned header text at the top
/// and the aspect-ratio-preserved `GS v 0` logo centered below it.
Future<Uint8List> buildLogoAndTextEscPosBuffer({
  required Uint8List logoBytes,
  String topText = '',
  LogoTextAlignment alignment = LogoTextAlignment.center,
  Future<MonoRasterImage?> Function(
    Uint8List bytes, {
    required int maxWidth,
    required int maxHeight,
    required bool blackIsOne,
  })? rasterizerOverride,
}) async {
  if (logoBytes.isEmpty) return Uint8List(0);

  final rasterize = rasterizerOverride ?? rasterizeLogoMaintainAspect;
  final raster = await rasterize(
    logoBytes,
    maxWidth: 240,
    maxHeight: 160,
    blackIsOne: true,
  );
  if (raster == null || raster.bytes.isEmpty) return Uint8List(0);

  final alignCode = switch (alignment) {
    LogoTextAlignment.left => 0x00,
    LogoTextAlignment.center => 0x01,
    LogoTextAlignment.right => 0x02,
  };

  final chunks = <Uint8List>[
    Uint8List.fromList([_esc, 0x40]), // ESC @ Init
    Uint8List.fromList([_gs, 0x4c, 0x00, 0x00]), // GS L 0 0
  ];

  final cleanText = _sanitizeEscPos(topText);
  if (cleanText.isNotEmpty) {
    final lines = _wrapText(cleanText, labelEscPosColumns, maxLines: 2);
    chunks.add(Uint8List.fromList([_esc, 0x61, alignCode]));
    chunks.add(Uint8List.fromList([_esc, 0x45, 0x01])); // Bold ON
    for (final line in lines) {
      chunks.add(_ascii('$line\n'));
    }
    chunks.add(Uint8List.fromList([_esc, 0x45, 0x00])); // Bold OFF
  }

  // Logo is always centered horizontally below the optional header text.
  chunks.add(Uint8List.fromList([_esc, 0x61, 0x01]));
  final xL = raster.widthBytes % 256;
  final xH = raster.widthBytes ~/ 256;
  final yL = raster.height % 256;
  final yH = raster.height ~/ 256;
  chunks.add(Uint8List.fromList([_gs, 0x76, 0x30, 0x00, xL, xH, yL, yH]));
  chunks.add(raster.bytes);
  chunks.add(_ascii('\n\n\n'));
  chunks.add(Uint8List.fromList([_gs, 0x56, 0x41, 0x03])); // Partial cut

  return _concat(chunks);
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

List<String> _wrapText(String text, int maxChars, {int maxLines = 2}) {
  final clean = text.trim();
  if (clean.isEmpty) return const [];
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
  return lines;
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
