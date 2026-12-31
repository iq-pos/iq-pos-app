import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';

// ══════════════════════════════════════════════════════
//  CODE 39 BARCODE
//
//  Draws the actual bars for a product's SKU, so the code on screen is the
//  same code a scanner reads back:
//
//      SKU  ──▶  Code 39 bars  ──▶  scan  ──▶  the same SKU  ──▶  product
//
//  Code 39 rather than a denser symbology because a SKU is not a number.
//  EAN-13 and UPC hold thirteen digits and nothing else, so `CHK-BUR-001`
//  cannot be expressed in either. Code 39 covers 0–9, A–Z and `- . space $ / +
//  %`, is self-checking, and every handheld gun on the market reads it out of
//  the box with no configuration.
//
//  Encoding is done here rather than through a package: it is one lookup table
//  and a loop, and the alternative is a dependency in the hot path of a till.
// ══════════════════════════════════════════════════════

/// Each character as its bar/space widths, one bit per narrow module.
///
/// A `1` is bar, a `0` is space; three consecutive identical bits are a wide
/// element. Every entry is 15 modules — nine elements, of which exactly three
/// are wide, which is what makes Code 39 self-checking.
const Map<String, String> _code39 = {
  '0': '101000111011101',
  '1': '111010001010111',
  '2': '101110001010111',
  '3': '111011100010101',
  '4': '101000111010111',
  '5': '111010001110101',
  '6': '101110001110101',
  '7': '101000101110111',
  '8': '111010001011101',
  '9': '101110001011101',
  'A': '111010100010111',
  'B': '101110100010111',
  'C': '111011101000101',
  'D': '101011100010111',
  'E': '111010111000101',
  'F': '101110111000101',
  'G': '101010001110111',
  'H': '111010100011101',
  'I': '101110100011101',
  'J': '101011100011101',
  'K': '111010101000111',
  'L': '101110101000111',
  'M': '111011101010001',
  'N': '101011101000111',
  'O': '111010111010001',
  'P': '101110111010001',
  'Q': '101010111000111',
  'R': '111010101110001',
  'S': '101110101110001',
  'T': '101011101110001',
  'U': '111000101010111',
  'V': '100011101010111',
  'W': '111000111010101',
  'X': '100010111010111',
  'Y': '111000101110101',
  'Z': '100011101110101',
  '-': '100010101110111',
  '.': '111000101011101',
  ' ': '100011101011101',
  r'$': '100010001000101',
  '/': '100010001010001',
  '+': '100010100010001',
  '%': '101000100010001',
  '*': '100010111011101', // start / stop, never part of the data
};

/// The characters Code 39 can carry, for validation and for error messages.
final Set<String> code39Alphabet =
    _code39.keys.where((k) => k != '*').toSet();

/// Whether [value] can be drawn as a Code 39 barcode.
///
/// Case-insensitive: Code 39 has no lowercase, so a lowercase SKU is encoded
/// uppercase and scans back uppercase. That is only safe because the lookup
/// matches case-insensitively; see [encodeCode39].
bool canEncodeCode39(String value) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return false;
  return trimmed.toUpperCase().split('').every(code39Alphabet.contains);
}

/// The characters in [value] that Code 39 cannot carry, deduplicated.
List<String> code39UnsupportedCharacters(String value) {
  final bad = <String>{};
  for (final ch in value.trim().toUpperCase().split('')) {
    if (!code39Alphabet.contains(ch)) bad.add(ch);
  }
  return bad.toList();
}

/// Turns [value] into a module string — `1` bar, `0` space — or null when it
/// contains something Code 39 cannot express.
///
/// Uppercased on the way in, because Code 39 has no lowercase form. A scanner
/// therefore reads `chk-bur-001` back as `CHK-BUR-001`; the lookup matches
/// case-insensitively so the product still resolves, but this is why the
/// caption under the bars shows the encoded form rather than the raw SKU —
/// what is printed should be what comes back.
String? encodeCode39(String value) {
  final data = value.trim().toUpperCase();
  if (data.isEmpty) return null;

  final buffer = StringBuffer();
  // Wrapped in the start/stop character, which is what tells a scanner where
  // the symbol begins and which direction it was swept in.
  for (final char in '*$data*'.split('')) {
    final pattern = _code39[char];
    if (pattern == null) return null;
    if (buffer.isNotEmpty) buffer.write('0'); // one narrow inter-character gap
    buffer.write(pattern);
  }
  return buffer.toString();
}

/// A scannable Code 39 barcode for [value].
///
/// Renders nothing but a short note when [value] cannot be encoded, rather
/// than drawing a barcode that would scan as the wrong thing or not at all.
class BarcodeView extends StatelessWidget {
  /// The code to encode — a product's SKU.
  final String value;

  /// Height of the bars alone; the caption sits below it.
  final double barHeight;

  /// Width of one narrow module.
  ///
  /// Two logical pixels is the floor for reading off a screen: a laser gun
  /// resolves roughly a third of a millimetre, and anything thinner turns the
  /// wide/narrow distinction into a coin toss at arm's length.
  final double moduleWidth;

  /// Whether to print the encoded text under the bars, as a real label does.
  final bool showCaption;

  const BarcodeView({
    super.key,
    required this.value,
    this.barHeight = 44,
    this.moduleWidth = 2,
    this.showCaption = true,
  });

  @override
  Widget build(BuildContext context) {
    final modules = encodeCode39(value);

    if (modules == null) {
      final bad = code39UnsupportedCharacters(value);
      return Text(
        bad.isEmpty
            ? 'No SKU — nothing to encode.'
            : 'Cannot be printed as a barcode: ${bad.join(' ')} '
                '${bad.length == 1 ? 'is' : 'are'} outside Code 39.',
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: AppConstants.posOrange,
          height: 1.4,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      );
    }

    final caption = value.trim().toUpperCase();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // White, always — a scanner reads reflected contrast, and the tinted
        // card behind this would cut it. The quiet zone is part of the symbol,
        // not padding: without it a gun cannot find the start character.
        Container(
          color: Colors.white,
          padding: EdgeInsets.symmetric(
            horizontal: moduleWidth * 10,
            vertical: 6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CustomPaint(
                size: Size(modules.length * moduleWidth, barHeight),
                painter: _Code39Painter(modules: modules, moduleWidth: moduleWidth),
              ),
              if (showCaption) ...[
                const SizedBox(height: 3),
                Text(
                  caption,
                  style: GoogleFonts.robotoMono(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.4,
                    color: Colors.black,
                  ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Code39Painter extends CustomPainter {
  final String modules;
  final double moduleWidth;

  const _Code39Painter({required this.modules, required this.moduleWidth});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black;

    // Runs of set modules are drawn as one rectangle rather than one per
    // module. Adjacent rects at fractional widths leave hairline seams that a
    // scanner reads as extra bars.
    var index = 0;
    while (index < modules.length) {
      if (modules[index] != '1') {
        index++;
        continue;
      }
      var end = index;
      while (end < modules.length && modules[end] == '1') {
        end++;
      }
      canvas.drawRect(
        Rect.fromLTWH(
          index * moduleWidth,
          0,
          (end - index) * moduleWidth,
          size.height,
        ),
        paint,
      );
      index = end;
    }
  }

  @override
  bool shouldRepaint(_Code39Painter old) =>
      old.modules != modules || old.moduleWidth != moduleWidth;
}
