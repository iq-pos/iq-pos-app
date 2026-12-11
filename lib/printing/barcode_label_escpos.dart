import 'dart:convert';
import 'dart:typed_data';

import '../widgets/barcode_view.dart' show canEncodeCode39;
import 'esc_pos.dart';

// ══════════════════════════════════════════════════════
//  BARCODE LABEL ESC/POS
//
//  A print job made of barcode labels, and nothing else.
//
//  Deliberately separate from `buildReceiptBuffer`: a label is not a receipt
//  with different content, it is a different document. It has no business
//  header, no logo, no address block, no order number, no items, no totals and
//  no "Thank You" — and folding it in as another `PrintDocument` branch would
//  put barcode conditions inside the code path that prints every customer
//  receipt and kitchen ticket in the building. This file shares the byte-level
//  primitives from `esc_pos.dart` and nothing above them.
//
//  The bars are drawn by the printer, not by us. ESC/POS has a native Code 39
//  command (`GS k`), so the printer renders the symbol at its own dot pitch —
//  crisp at any size, and immune to the rounding that makes a rasterised
//  barcode unscannable when its module width lands between dots.
// ══════════════════════════════════════════════════════

const int _escB = 0x1b;
const int _gsB = 0x1d;

Uint8List _b(String s) => Uint8List.fromList(utf8.encode(s));

final Uint8List _initLabel = Uint8List.fromList([_escB, 0x40]);
final Uint8List _centre = Uint8List.fromList([_escB, 0x61, 0x01]);
final Uint8List _boldOnB = Uint8List.fromList([_escB, 0x45, 0x01]);
final Uint8List _boldOffB = Uint8List.fromList([_escB, 0x45, 0x00]);

/// `GS V A 3` — the same partial cut the receipt builder uses, so a barcode
/// batch tears off exactly like every other job from this printer.
final Uint8List _cutLabel = Uint8List.fromList([_gsB, 0x56, 0x41, 0x03]);

/// `GS H 2` — print the human-readable text below the bars.
///
/// The printer's own caption rather than one of ours: it is positioned and
/// spaced by the firmware relative to the symbol it just drew, which is what
/// keeps it out of the quiet zone.
final Uint8List _hriBelow = Uint8List.fromList([_gsB, 0x48, 0x02]);

/// `GS f 0` — HRI in font A, the larger of the two.
final Uint8List _hriFontA = Uint8List.fromList([_gsB, 0x66, 0x00]);

/// One product's label.
///
/// Carries only what a label needs. Deliberately not a [ReceiptData]: that
/// type is shaped around orders, and reusing it here would mean inventing an
/// empty order for every barcode printed.
class BarcodeLabel {
  final String productName;

  /// The SKU. This is the barcode value — nothing else is encoded, and no
  /// separate number is generated.
  final String sku;

  const BarcodeLabel({required this.productName, required this.sku});

  /// Whether this label can actually be printed.
  ///
  /// False for a product with no SKU, and for one whose SKU contains a
  /// character Code 39 cannot carry. Both are refused before anything reaches
  /// the printer rather than after — a thermal printer handed an invalid
  /// barcode payload prints a blank strip or garbage, and the operator finds
  /// out by looking at wasted paper.
  bool get isPrintable => canEncodeCode39(sku);

  /// What the printer is told to encode: uppercase, because Code 39 has no
  /// lowercase form and the printer would reject or mangle it.
  String get encodedValue => sku.trim().toUpperCase();
}

/// Bar height in dots. About 12 mm at the 203 dpi every receipt printer uses —
/// the practical floor for a handheld scanner to get a clean read across a
/// counter.
const int _barHeightDots = 96;

/// `GS w` module width, in dots.
///
/// Three on 80 mm paper, two on 58 mm. A Code 39 symbol is wide — roughly 16
/// modules per character plus the start/stop pair — so an 11-character SKU at
/// width 3 needs about 600 dots, which fits 80 mm (576 dots) only just. On
/// 58 mm (384 dots) the same symbol has to drop to 2 or it runs off the edge
/// and stops scanning altogether.
int _moduleWidthFor(String paperSize) =>
    paperSize == PaperSize.mm58 ? 2 : 3;

/// Builds one batch of labels as a single print job, ending in a paper cut.
///
/// The cut is part of the batch rather than a separate write: sending it as
/// its own job lets a printer with a queue interleave it between batches, and
/// a cut that lands mid-batch slices a label in half.
///
/// Unprintable labels are skipped here as a backstop. The caller is expected
/// to have refused them already and told the operator why — silently dropping
/// one would leave somebody counting labels and coming up short.
Uint8List buildBarcodeBatch(
  List<BarcodeLabel> labels, {
  String paperSize = PaperSize.mm80,
}) {
  final printable = labels.where((l) => l.isPrintable).toList();
  final width = charsPerLine[paperSize] ?? 48;
  final moduleWidth = _moduleWidthFor(paperSize);

  final parts = <Uint8List>[
    _initLabel,
    _centre,
  ];

  for (var i = 0; i < printable.length; i++) {
    final label = printable[i];

    // Product name, bold so the label is identifiable at a glance while
    // somebody is sticking it on a shelf.
    parts
      ..add(_boldOnB)
      ..add(_b('${_clipName(label.productName, width)}\n'))
      ..add(_boldOffB)
      ..add(_b('\n'));

    // Barcode geometry, set per label rather than once at the top: a printer
    // reset by a previous job would otherwise fall back to its defaults
    // partway through a batch.
    parts
      ..add(Uint8List.fromList([_gsB, 0x68, _barHeightDots])) // GS h
      ..add(Uint8List.fromList([_gsB, 0x77, moduleWidth])) // GS w
      ..add(_hriBelow)
      ..add(_hriFontA)
      ..add(_code39(label.encodedValue));

    // Gap before the next label. Three lines reads as a boundary without
    // spending the paper a full cut between every label would.
    parts.add(_b(i == printable.length - 1 ? '\n' : '\n\n\n'));
  }

  parts
    ..add(_b('\n\n\n'))
    ..add(_cutLabel);

  return _joinBytes(parts);
}

/// `GS k 69 n d1..dn` — Code 39, length-prefixed.
///
/// The length-prefixed form (m = 69) rather than the older NUL-terminated one
/// (m = 4): the terminator form ends at the first zero byte, which makes the
/// command's meaning depend on the payload. A length prefix cannot be ended
/// early by its own data.
///
/// The start and stop asterisks are not sent. Every ESC/POS printer adds them
/// itself for Code 39, and passing them explicitly makes conforming firmware
/// encode a literal `*` and produce a symbol that scans with stray characters
/// on both ends.
Uint8List _code39(String value) {
  final data = utf8.encode(value);
  return Uint8List.fromList([_gsB, 0x6b, 69, data.length, ...data]);
}

/// Keeps a long product name on one line.
///
/// Wrapping would push the label's own height around and make a batch of ten
/// an unpredictable length of paper; the SKU below the bars is the identifier
/// that has to be exact, and it is never truncated.
String _clipName(String name, int width) {
  final trimmed = name.trim();
  if (trimmed.length <= width) return trimmed;
  return '${trimmed.substring(0, width - 1)}…';
}

Uint8List _joinBytes(List<Uint8List> parts) {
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
