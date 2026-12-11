import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/models/product_model.dart';
import 'package:flutter_frontend/screens/quick_sale_screen.dart';
import 'package:flutter_frontend/services/product_service.dart';
import 'package:flutter_frontend/widgets/cart_line_total.dart';
import 'package:flutter_frontend/widgets/custom_numeric_keypad.dart';
import 'package:flutter_frontend/widgets/discount_dialog.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('CustomNumericKeypad Helper Logic', () {
    test('appendKey appends regular digits and respects first input', () {
      expect(CustomNumericKeypad.appendKey('', '5'), '5');
      expect(CustomNumericKeypad.appendKey('5', '0'), '50');
      expect(CustomNumericKeypad.appendKey('50', '2'), '502');

      // First input replaces existing
      expect(CustomNumericKeypad.appendKey('30.00', '4', isFirstInput: true), '4');
      expect(CustomNumericKeypad.appendKey('30.00', '.', isFirstInput: true), '0.');
    });

    test('appendKey handles decimal points properly', () {
      expect(CustomNumericKeypad.appendKey('', '.'), '0.');
      expect(CustomNumericKeypad.appendKey('12', '.'), '12.');
      // Multiple decimals ignored
      expect(CustomNumericKeypad.appendKey('12.', '.'), '12.');
      expect(CustomNumericKeypad.appendKey('12.5', '.'), '12.5');

      // Max decimal places (2)
      expect(CustomNumericKeypad.appendKey('12.5', '5'), '12.55');
      expect(CustomNumericKeypad.appendKey('12.55', '5'), '12.55');
    });

    test('appendKey handles double zero 00', () {
      expect(CustomNumericKeypad.appendKey('', '00'), '0');
      expect(CustomNumericKeypad.appendKey('0', '00'), '0');
      expect(CustomNumericKeypad.appendKey('5', '00'), '500');
      expect(CustomNumericKeypad.appendKey('5.1', '00'), '5.10');
      expect(CustomNumericKeypad.appendKey('5.12', '00'), '5.12');
    });

    test('handleBackspace removes trailing characters', () {
      expect(CustomNumericKeypad.handleBackspace('123'), '12');
      expect(CustomNumericKeypad.handleBackspace('1'), '');
      expect(CustomNumericKeypad.handleBackspace(''), '');
    });
  });

  group('CustomNumericKeypad Widget', () {
    testWidgets('renders all keypad buttons and handles key taps', (tester) async {
      String entered = '';
      bool backspaced = false;
      bool cleared = false;
      String selectedPreset = '';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomNumericKeypad(
              onKeyPress: (k) => entered += k,
              onBackspace: () => backspaced = true,
              onClear: () => cleared = true,
              presets: const ['10%', '20%'],
              onPresetSelected: (p) => selectedPreset = p,
            ),
          ),
        ),
      );

      // Verify digits 0-9 and .
      for (int i = 0; i <= 9; i++) {
        expect(find.text('$i'), findsOneWidget);
      }
      expect(find.text('.'), findsOneWidget);
      expect(find.byIcon(Icons.backspace_outlined), findsOneWidget);
      expect(find.text('10%'), findsOneWidget);
      expect(find.text('20%'), findsOneWidget);

      // Tap 5, 2, .
      await tester.tap(find.text('5'));
      await tester.tap(find.text('2'));
      await tester.tap(find.text('.'));
      expect(entered, '52.');

      // Tap backspace
      await tester.tap(find.byIcon(Icons.backspace_outlined));
      expect(backspaced, isTrue);

      // Tap preset
      await tester.tap(find.text('20%'));
      expect(selectedPreset, '20%');
    });
  });

  group('Discount Dialog with Custom Number Pad', () {
    testWidgets('displays split layout: left details and right custom keypad', (tester) async {
      DiscountResult? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  result = await showDiscountDialog(
                    ctx,
                    currentType: 'fixed',
                    currentValue: 0.0,
                    subtotal: 100.0,
                  );
                },
                child: const Text('Open Discount'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Discount'));
      await tester.pumpAndSettle();

      // Left section elements
      expect(find.text('Apply Discount'), findsOneWidget);
      expect(find.text('Current Subtotal: ₹100.00'), findsOneWidget);
      expect(find.text('Fixed (₹)'), findsOneWidget);
      expect(find.text('Percentage (%)'), findsOneWidget);
      expect(find.text('Discount Applied:'), findsOneWidget);
      expect(find.text('New Subtotal:'), findsOneWidget);

      // Right section keypad
      expect(find.text('Quick Select / Keypad'), findsOneWidget);
      expect(find.byType(CustomNumericKeypad), findsOneWidget);
      expect(find.text('₹50'), findsOneWidget);

      // Tap '5' then '0' on the custom keypad
      await tester.tap(find.widgetWithText(Ink, '5'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, '0'));
      await tester.pumpAndSettle();

      expect(find.text('- ₹50.00'), findsOneWidget);
      expect(find.text('₹50.00'), findsWidgets);

      // Tap Apply
      await tester.tap(find.widgetWithText(ElevatedButton, 'Apply'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.type, 'fixed');
      expect(result!.value, 50.0);
    });

    testWidgets('preset buttons and percentage calculation work seamlessly', (tester) async {
      DiscountResult? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  result = await showDiscountDialog(
                    ctx,
                    currentType: 'percentage',
                    currentValue: 0.0,
                    subtotal: 200.0,
                  );
                },
                child: const Text('Open Discount'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Discount'));
      await tester.pumpAndSettle();

      // Percentage presets are shown
      expect(find.text('10%'), findsOneWidget);
      expect(find.text('20%'), findsOneWidget);

      // Tap preset 10%
      await tester.tap(find.text('10%'));
      await tester.pumpAndSettle();

      // 10% of 200 is 20 discount -> new subtotal 180
      expect(find.text('- ₹20.00'), findsOneWidget);
      expect(find.text('₹180.00'), findsOneWidget);

      // Tap Apply
      await tester.tap(find.widgetWithText(ElevatedButton, 'Apply'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.type, 'percentage');
      expect(result!.value, 10.0);
    });
  });

  group('Price Update Dialog with Custom Number Pad', () {
    testWidgets('displays split layout and allows typing price via custom keypad', (tester) async {
      double? updatedTotal;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () async {
                  updatedTotal = await showPriceUpdateDialog(
                    ctx,
                    productName: 'Paneer Butter Masala',
                    quantity: 2,
                    currentTotal: 300.0,
                  );
                },
                child: const Text('Update Price'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Update Price'));
      await tester.pumpAndSettle();

      // Left section
      expect(find.text('Update Price'), findsWidgets);
      expect(find.text('Paneer Butter Masala'), findsOneWidget);
      expect(find.text('Total for 2 items'), findsOneWidget);
      expect(find.text('₹150.00 each × 2'), findsOneWidget);

      // Right section
      expect(find.text('Enter Price / Keypad'), findsOneWidget);
      expect(find.byType(CustomNumericKeypad), findsOneWidget);

      // Use the custom keypad to type '2', '8', '0'
      await tester.tap(find.widgetWithText(Ink, '2'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, '8'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, '0'));
      await tester.pumpAndSettle();

      // 280 / 2 = 140 each
      expect(find.text('₹140.00 each × 2'), findsOneWidget);

      // Tap Update
      await tester.tap(find.widgetWithText(ElevatedButton, 'Update'));
      await tester.pumpAndSettle();

      expect(updatedTotal, 280.0);
    });
  });
}
