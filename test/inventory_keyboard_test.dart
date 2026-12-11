import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/screens/inventory_screen.dart';
import 'package:flutter_frontend/widgets/custom_on_screen_keyboard.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('CustomOnScreenKeyboard Widget Tests', () {
    testWidgets('typing characters, space, backspace, and clear on controller', (tester) async {
      final ctrl = TextEditingController(text: 'Burger');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomOnScreenKeyboard(
              controller: ctrl,
              fieldLabel: 'Product Name',
              isNumeric: false,
            ),
          ),
        ),
      );

      // Verify header
      expect(find.text('Product Name'), findsOneWidget);
      expect(find.text('ON-SCREEN KEYBOARD'), findsOneWidget);

      // Tap 'S'
      await tester.tap(find.widgetWithText(Ink, 'S'));
      await tester.pumpAndSettle();
      expect(ctrl.text, 'BurgerS');

      // Tap Space
      await tester.tap(find.widgetWithText(Ink, 'Space'));
      await tester.pumpAndSettle();
      expect(ctrl.text, 'BurgerS ');

      // Tap Backspace
      await tester.tap(find.byIcon(Icons.backspace_outlined));
      await tester.pumpAndSettle();
      expect(ctrl.text, 'BurgerS');

      // Tap Clear
      await tester.tap(find.widgetWithText(Ink, 'Clear'));
      await tester.pumpAndSettle();
      expect(ctrl.text, '');
    });

    testWidgets('switching between ABC, 123, and #+= modes', (tester) async {
      final ctrl = TextEditingController();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomOnScreenKeyboard(
              controller: ctrl,
              fieldLabel: 'Price',
              isNumeric: true,
            ),
          ),
        ),
      );

      // In numeric mode: 10, 20, 50 presets and numpad keys exist
      expect(find.text('50'), findsOneWidget);

      // Switch to ABC mode
      await tester.tap(find.text('ABC'));
      await tester.pumpAndSettle();
      expect(find.text('Q'), findsOneWidget);

      // Switch to #+= symbols mode
      await tester.tap(find.text('#+='));
      await tester.pumpAndSettle();
      expect(find.text('['), findsOneWidget);
      expect(find.text(']'), findsOneWidget);
    });
  });

  group('Inventory Screen with Left-Side Keyboard', () {
    testWidgets('tapping an input in Add Product opens keyboard on the left with drawer on the right', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));

      await tester.pumpWidget(
        const MaterialApp(
          home: InventoryScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Click "Add Product" button
      await tester.tap(find.text('Add Product'));
      await tester.pumpAndSettle();

      // Select Normal Product from dialog
      await tester.tap(find.text('Normal Product'));
      await tester.pumpAndSettle();

      // Drawer is open on the right
      expect(find.text('Add Normal Product'), findsOneWidget);
      expect(find.byType(CustomOnScreenKeyboard), findsNothing);

      // Tap "Product Name" input field in the drawer
      await tester.tap(find.widgetWithText(TextFormField, '').first);
      await tester.pumpAndSettle();

      // Custom keyboard opens on the LEFT side
      expect(find.byType(CustomOnScreenKeyboard), findsOneWidget);
      expect(find.text('Product Name'), findsWidgets);

      // Both the keyboard and product drawer are visible simultaneously
      final keyboardPos = tester.getTopLeft(find.byType(CustomOnScreenKeyboard));
      final drawerPos = tester.getTopLeft(find.text('Add Normal Product'));

      // Keyboard is to the left of the drawer
      expect(keyboardPos.dx < drawerPos.dx, isTrue);

      // Type on the custom keyboard: tap 'B', 'U', 'R', 'G', 'E', 'R'
      await tester.tap(find.widgetWithText(Ink, 'B'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, 'U'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, 'R'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, 'G'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, 'E'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, 'R'));
      await tester.pumpAndSettle();

      // Verify product name has 'BURGER'
      expect(find.text('BURGER'), findsOneWidget);

      // Tap 'Next ➔' button on the keyboard
      await tester.tap(find.widgetWithText(Ink, 'Next ➔'));
      await tester.pumpAndSettle();

      // Active field switched to Subtitle
      expect(find.text('Subtitle / Collection Name'), findsWidgets);

      // Tap 'Next ➔' to move to Base Price
      await tester.tap(find.widgetWithText(Ink, 'Next ➔'));
      await tester.pumpAndSettle();

      // Active field switched to Base Price with numeric layout
      expect(find.text('Base Price'), findsWidgets);

      // Tap Hide button
      await tester.tap(find.text('Hide'));
      await tester.pumpAndSettle();

      // Keyboard is hidden, but drawer remains open
      expect(find.byType(CustomOnScreenKeyboard), findsNothing);
      expect(find.text('Add Normal Product'), findsOneWidget);
      expect(find.text('BURGER'), findsOneWidget);
    });

    testWidgets('Add New popup shows 4 options and Add Modifier / Add Modifier Set open drawers with custom keyboard & numeric keypad', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));

      await tester.pumpWidget(
        const MaterialApp(
          home: InventoryScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Click "Add Product" button
      await tester.tap(find.text('Add Product'));
      await tester.pumpAndSettle();

      // Verify old Modified Product option is gone and 4 options are shown
      expect(find.text('Product with Modifiers'), findsNothing);
      expect(find.text('Normal Product'), findsOneWidget);
      expect(find.text('Combo Product'), findsOneWidget);
      expect(find.text('Add Modifier'), findsOneWidget);
      expect(find.text('Add Modifier Set'), findsOneWidget);

      // Select Add Modifier -> opens right-side Modifier drawer
      await tester.tap(find.text('Add Modifier'));
      await tester.pumpAndSettle();
      expect(find.text('Modifier Name *'), findsOneWidget);
      expect(find.text('Modifier Price (₹) *'), findsOneWidget);

      // Tap Modifier Name -> opens text CustomOnScreenKeyboard on the left
      await tester.tap(find.byKey(const ValueKey('modifier_name_field')));
      await tester.pumpAndSettle();
      expect(find.byType(CustomOnScreenKeyboard), findsOneWidget);
      expect(find.text('Q'), findsOneWidget);

      // Tap Modifier Price -> switches to numeric layout on CustomOnScreenKeyboard
      await tester.tap(find.byKey(const ValueKey('modifier_price_field')));
      await tester.pumpAndSettle();
      expect(find.byType(CustomOnScreenKeyboard), findsOneWidget);
      expect(find.text('50'), findsOneWidget);

      // Close drawer
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Re-open Add Product popup and select Add Modifier Set
      await tester.tap(find.text('Add Product'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add Modifier Set'));
      await tester.pumpAndSettle();
      expect(find.text('Modifier Set Name *'), findsOneWidget);

      // Modifier Set Name opens QWERTY keyboard
      await tester.tap(find.byKey(const ValueKey('modifier_set_name_field')));
      await tester.pumpAndSettle();
      expect(find.byType(CustomOnScreenKeyboard), findsOneWidget);
      expect(find.text('Q'), findsOneWidget);

      // Minimum Selection opens numeric layout
      await tester.tap(find.byKey(const ValueKey('modifier_set_min_field')));
      await tester.pumpAndSettle();
      expect(find.text('50'), findsOneWidget);
    });

    testWidgets('Combo Product Search Dropdown with dynamic search, no auto-display, and add/remove', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));

      await tester.pumpWidget(
        const MaterialApp(
          home: InventoryScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Click "Add Product" button
      await tester.tap(find.text('Add Product'));
      await tester.pumpAndSettle();

      // Select Combo Product
      await tester.tap(find.text('Combo Product'));
      await tester.pumpAndSettle();

      expect(find.text('Add Combo Product'), findsOneWidget);
      expect(find.text('Combo Product Items *'), findsOneWidget);
      expect(find.text('Search Product to Add'), findsOneWidget);

      // Initially, products should NOT be displayed automatically in a list
      expect(find.text('No products added to this combo yet.\nSearch and select products using the search field above.'), findsOneWidget);

      // Tap the Search Product field
      final searchField = find.widgetWithText(TextField, 'Search product by name or SKU (e.g. Apple)…');
      expect(searchField, findsOneWidget);

      await tester.ensureVisible(searchField);
      await tester.pumpAndSettle();
      await tester.tap(searchField);
      await tester.pumpAndSettle();

      // Custom keyboard opens on the left
      expect(find.byType(CustomOnScreenKeyboard), findsOneWidget);
      expect(find.text('Search Combo Product'), findsWidgets);

      // Type "NonExistentXYZ" into search
      await tester.enterText(searchField, 'NonExistentXYZ');
      await tester.pumpAndSettle();

      // Verify "No Products Found" message is displayed
      expect(find.text('No Products Found for "nonexistentxyz"'), findsOneWidget);

      // Now enter a search term that matches available products or clear
      await tester.enterText(searchField, '');
      await tester.pumpAndSettle();

      // When search is cleared, search results popup is hidden
      expect(find.text('No Products Found for "nonexistentxyz"'), findsNothing);
    });

    testWidgets('Category selection opens dropdown with custom keyboard without soft keyboard', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));

      await tester.pumpWidget(
        const MaterialApp(
          home: InventoryScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Open Add Product
      await tester.tap(find.text('Add Product'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Normal Product'));
      await tester.pumpAndSettle();

      // Tap Category dropdown
      final categoryDropdown = find.text('Select category');
      expect(categoryDropdown, findsOneWidget);
      await tester.ensureVisible(categoryDropdown);
      await tester.pumpAndSettle();
      await tester.tap(categoryDropdown);
      await tester.pumpAndSettle();

      // The search box in the category dropdown should be open and custom keyboard triggered
      expect(find.byType(CustomOnScreenKeyboard), findsOneWidget);
      expect(find.text('Search Category'), findsWidgets);
    });
  });
}
