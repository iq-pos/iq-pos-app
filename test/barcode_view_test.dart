import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_frontend/widgets/barcode_view.dart';

// ══════════════════════════════════════════════════════
//  CODE 39 ENCODING
//
//  The bars drawn on screen have to come back off a scanner as the same SKU
//  they were generated from. Everything below is about that round trip: a
//  wrong module pattern produces a barcode that either will not read or —
//  worse — reads as a different code and rings up the wrong product.
// ══════════════════════════════════════════════════════

/// Splits a module string into element widths, the form the Code 39 spec is
/// written in: nine elements per character, alternating bar and space.
List<int> runLengths(String modules) {
  final runs = <int>[];
  var i = 0;
  while (i < modules.length) {
    var j = i;
    while (j < modules.length && modules[j] == modules[i]) {
      j++;
    }
    runs.add(j - i);
    i = j;
  }
  return runs;
}

void main() {
  group('encodeCode39', () {
    test('wraps the data in the start and stop character', () {
      final encoded = encodeCode39('A')!;

      // * A * = three characters at 15 modules, joined by two 1-module gaps.
      expect(encoded.length, 15 * 3 + 2);
      // The start character's own pattern, at both ends.
      expect(encoded.startsWith('100010111011101'), isTrue);
      expect(encoded.endsWith('100010111011101'), isTrue);
    });

    test('a bar begins and ends every symbol', () {
      // A symbol that started on a space would have no detectable edge.
      final encoded = encodeCode39('CHK-BUR-001')!;
      expect(encoded[0], '1');
      expect(encoded[encoded.length - 1], '1');
    });

    test('every character uses exactly three wide elements', () {
      // This is what makes Code 39 self-checking; a table typo shows up here.
      //
      // Padded with 'A' either side rather than encoded alone, because the
      // space character is a legal Code 39 symbol but trims away to nothing on
      // its own — the padding is what lets it be checked with the rest.
      for (final char in code39Alphabet) {
        final encoded = encodeCode39('A${char}A')!;
        // * A <char> A * — each pattern is 15 modules with a 1-module gap
        // between, so the character under test starts at 32.
        final body = encoded.substring(32, 47);

        final wide = runLengths(body).where((n) => n == 3).length;
        expect(wide, 3, reason: '"$char" should have three wide elements');
        expect(runLengths(body).length, 9,
            reason: '"$char" should have nine elements');
      }
    });

    test('a space is legal inside a code but is not a code on its own', () {
      expect(encodeCode39('A B'), isNotNull);
      expect(encodeCode39(' '), isNull);
    });

    test('characters are separated by exactly one narrow gap', () {
      final encoded = encodeCode39('AB')!;
      // * A B * — four characters, three gaps.
      expect(encoded.length, 15 * 4 + 3);
    });

    test('a hyphenated SKU encodes', () {
      // The realistic case, and the reason Code 39 was chosen over EAN-13.
      expect(encodeCode39('CHK-BUR-001'), isNotNull);
      expect(canEncodeCode39('CHK-BUR-001'), isTrue);
    });

    test('lowercase is encoded as uppercase', () {
      // Code 39 has no lowercase. Both must produce the same symbol, or a
      // lowercase SKU would print bars nothing could read.
      expect(encodeCode39('chk-001'), encodeCode39('CHK-001'));
    });

    test('surrounding whitespace is trimmed, not encoded', () {
      expect(encodeCode39('  CHK-001 '), encodeCode39('CHK-001'));
    });

    test('an unsupported character refuses rather than guessing', () {
      // Silently dropping it would print a barcode that scans as a different
      // SKU than the one on the product.
      expect(encodeCode39('CHK_001'), isNull);
      expect(canEncodeCode39('CHK_001'), isFalse);
      expect(code39UnsupportedCharacters('CHK_001'), ['_']);
    });

    test('an empty value encodes nothing', () {
      expect(encodeCode39(''), isNull);
      expect(encodeCode39('   '), isNull);
      expect(canEncodeCode39(''), isFalse);
    });

    test('the unsupported list is deduplicated and readable', () {
      expect(code39UnsupportedCharacters('A#B#C~'), containsAll(['#', '~']));
      expect(code39UnsupportedCharacters('A#B#C~'), hasLength(2));
    });
  });

  group('BarcodeView', () {
    Future<void> pump(WidgetTester tester, String value) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: Center(child: BarcodeView(value: value))),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('draws bars and prints the code beneath them', (tester) async {
      await pump(tester, 'CHK-BUR-001');

      expect(find.byType(CustomPaint), findsWidgets);
      // The caption is what a person reads back when a scan misbehaves.
      expect(find.text('CHK-BUR-001'), findsOneWidget);
    });

    testWidgets('the caption shows what was actually encoded', (tester) async {
      // Uppercase, because that is what the scanner will read back.
      await pump(tester, 'chk-001');
      expect(find.text('CHK-001'), findsOneWidget);
    });

    testWidgets('an unencodable SKU says so instead of drawing bars',
        (tester) async {
      await pump(tester, 'CHK_001');

      expect(find.textContaining('Cannot be printed as a barcode'),
          findsOneWidget);
      expect(find.textContaining('_'), findsOneWidget);
    });

    testWidgets('the symbol is wider than the code is long', (tester) async {
      // Sanity on the module maths: eleven characters plus start/stop cannot
      // fit in a handful of pixels, and a squeezed symbol will not scan.
      await pump(tester, 'CHK-BUR-001');

      final paint = tester.widgetList<CustomPaint>(find.byType(CustomPaint));
      final widest = paint
          .map((p) => p.size.width)
          .fold<double>(0, (a, b) => a > b ? a : b);

      // 13 characters × 15 modules + 12 gaps = 207 modules, ≥2px each.
      expect(widest, greaterThanOrEqualTo(207 * 2));
    });
  });
}
