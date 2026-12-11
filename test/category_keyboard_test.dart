import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/category_model.dart';
import 'package:flutter_frontend/screens/category_screen.dart';
import 'package:flutter_frontend/widgets/category_dialog.dart';
import 'package:flutter_frontend/widgets/custom_on_screen_keyboard.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Category Dialog with Right-Side Custom Keyboard', () {
    testWidgets('Add Category opens centered, tapping input shifts popup to left and opens keyboard on right', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showCategoryDialog(
                  context: context,
                  onCategorySaved: () {},
                  showSnackBar: (msg, {isError = false}) {},
                ),
                child: const Text('Open Add Category'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Dialog
      await tester.tap(find.text('Open Add Category'));
      await tester.pumpAndSettle();

      // Dialog is open and centered
      expect(find.text('Add New Category'), findsOneWidget);
      expect(find.byType(CustomOnScreenKeyboard), findsNothing);

      // Tap on Category Name input field
      await tester.tap(find.widgetWithText(TextFormField, '').first);
      await tester.pumpAndSettle();

      // Keyboard is now open on the RIGHT side, and Popup is on the LEFT side
      expect(find.byType(CustomOnScreenKeyboard), findsOneWidget);
      expect(find.text('Category Name'), findsWidgets);

      final popupPos = tester.getTopLeft(find.text('Add New Category'));
      final keyboardPos = tester.getTopLeft(find.byType(CustomOnScreenKeyboard));

      // Popup is to the left of the keyboard
      expect(popupPos.dx < keyboardPos.dx, isTrue);

      // Both are visible simultaneously
      expect(find.text('Add New Category'), findsOneWidget);
      expect(find.byType(CustomOnScreenKeyboard), findsOneWidget);

      // Type "DRINKS" using the custom keyboard
      await tester.tap(find.widgetWithText(Ink, 'D'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, 'R'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, 'I'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, 'N'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, 'K'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, 'S'));
      await tester.pumpAndSettle();

      expect(find.text('DRINKS'), findsOneWidget);

      // Tap 'Next ➔' on keyboard to switch focus to Description
      await tester.tap(find.widgetWithText(Ink, 'Next ➔'));
      await tester.pumpAndSettle();

      expect(find.text('Description'), findsWidgets);

      // Type "HOT" in description
      await tester.tap(find.widgetWithText(Ink, 'H'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, 'O'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(Ink, 'T'));
      await tester.pumpAndSettle();

      expect(find.text('HOT'), findsOneWidget);

      // Tap 'Hide' button on keyboard
      await tester.tap(find.text('Hide'));
      await tester.pumpAndSettle();

      // Keyboard hides, popup remains open with typed content
      expect(find.byType(CustomOnScreenKeyboard), findsNothing);
      expect(find.text('Add New Category'), findsOneWidget);
      expect(find.text('DRINKS'), findsOneWidget);
      expect(find.text('HOT'), findsOneWidget);
    });

    testWidgets('Edit Category opens with pre-populated values and allows keyboard editing', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));

      final existingCategory = CategoryModel(
        id: 5,
        name: 'Desserts',
        description: 'Sweet treats',
        status: 'Active',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showCategoryDialog(
                  context: context,
                  category: existingCategory,
                  onCategorySaved: () {},
                  showSnackBar: (msg, {isError = false}) {},
                ),
                child: const Text('Open Edit Category'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open Edit Dialog
      await tester.tap(find.text('Open Edit Category'));
      await tester.pumpAndSettle();

      expect(find.text('Edit Category'), findsOneWidget);
      expect(find.text('Desserts'), findsOneWidget);
      expect(find.text('Sweet treats'), findsOneWidget);

      // Tap description input
      await tester.tap(find.text('Sweet treats'));
      await tester.pumpAndSettle();

      // Keyboard opens on the right side
      expect(find.byType(CustomOnScreenKeyboard), findsOneWidget);
      expect(find.text('Description'), findsWidgets);

      // Clear button on keyboard
      await tester.tap(find.widgetWithText(Ink, 'Clear'));
      await tester.pumpAndSettle();

      expect(find.text('Sweet treats'), findsNothing);
    });

    testWidgets('CategoryScreen Add Category button launches CategoryDialog with keyboard support', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CategoryScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap "Add Category" button on screen header
      await tester.tap(find.text('Add Category'));
      await tester.pumpAndSettle();

      expect(find.text('Add New Category'), findsOneWidget);

      // Tap input field
      await tester.tap(find.widgetWithText(TextFormField, '').first);
      await tester.pumpAndSettle();

      // Custom keyboard opens on the right
      expect(find.byType(CustomOnScreenKeyboard), findsOneWidget);

      // Cancel closes dialog
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.text('Add New Category'), findsNothing);
      expect(find.byType(CustomOnScreenKeyboard), findsNothing);
    });
  });
}
