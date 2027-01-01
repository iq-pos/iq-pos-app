import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../constants/app_fonts.dart';
import '../printing/esc_pos.dart';

/// Displays [lines] in the exact receipt-style thermal paper layout used for
/// ESC/POS printing, supporting vertical scrolling for lengthy reports.
class ThermalReceiptPreview extends StatelessWidget {
  final List<ThermalReceiptLine> lines;
  final String paperSize;
  final ScrollController? scrollController;
  final Uint8List? logoBytes;

  const ThermalReceiptPreview({
    super.key,
    required this.lines,
    this.paperSize = PaperSize.mm80,
    this.scrollController,
    this.logoBytes,
  });

  @override
  Widget build(BuildContext context) {
    final is58 = paperSize == PaperSize.mm58;
    // Match exact rendered monospace line width (+ 40px horizontal card padding)
    // so centered headers/separators align identically with left-aligned rows:
    // - 80mm: 48 chars × Roboto Mono 11.5px (~6.9px/char) ≈ 332px + 40px = 372px
    // - 58mm: 32 chars × Roboto Mono 9.5px  (~5.7px/char) ≈ 183px + 40px = 240px (min comfy card)
    final paperWidth = is58 ? 240.0 : 372.0;
    final baseFontSize = is58 ? 9.5 : 11.5;
    final doubleFontSize = is58 ? 12.5 : 16.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final effectiveWidth = constraints.maxWidth.isFinite
            ? (constraints.maxWidth < paperWidth
                ? constraints.maxWidth
                : paperWidth)
            : paperWidth;

        return Scrollbar(
          controller: scrollController,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: scrollController,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            child: SizedBox(
              width: constraints.maxWidth.isFinite
                  ? (constraints.maxWidth - 48).clamp(0.0, double.infinity)
                  : null,
              child: Center(
                child: Container(
                  width: effectiveWidth,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppConstants.posBorderMedium),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.06),
                        blurRadius: 16,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (logoBytes != null && logoBytes!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Center(
                            child: Image.memory(
                              logoBytes!,
                              width: 120,
                              height: 60,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                      for (final line in lines)
                        _buildLine(
                          line,
                          baseFontSize: baseFontSize,
                          doubleFontSize: doubleFontSize,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLine(
    ThermalReceiptLine line, {
    required double baseFontSize,
    required double doubleFontSize,
  }) {
    if (line.text.isEmpty) {
      return const SizedBox(height: 10);
    }

    final isCentered = line.align == ThermalLineAlign.center;
    final fontSize = line.doubleSize ? doubleFontSize : baseFontSize;

    final style = GoogleFonts.robotoMono(
      fontSize: fontSize,
      height: line.doubleSize ? 1.35 : 1.48,
      fontWeight:
          (line.bold || line.doubleSize) ? FontWeight.w700 : FontWeight.w500,
      color: line.isSeparator ? Colors.black54 : Colors.black,
    ).copyWith(fontFamilyFallback: const ['Roboto Mono', kTamilFontFamily]);

    return Padding(
      padding: EdgeInsets.symmetric(vertical: line.doubleSize ? 2.5 : 0.5),
      child: Align(
        alignment: isCentered ? Alignment.center : Alignment.centerLeft,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: isCentered ? Alignment.center : Alignment.centerLeft,
          child: Text(
            line.text,
            softWrap: false,
            textAlign: isCentered ? TextAlign.center : TextAlign.left,
            style: style,
          ),
        ),
      ),
    );
  }
}

