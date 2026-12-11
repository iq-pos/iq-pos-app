import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/widgets/app_dropdown.dart';

const _sixCategories = [
  AppDropdownItem(value: 1, label: 'Starters'),
  AppDropdownItem(value: 2, label: 'Main Course'),
  AppDropdownItem(value: 3, label: 'Breads'),
  AppDropdownItem(value: 4, label: 'Beverages'),
  AppDropdownItem(value: 5, label: 'Desserts'),
  AppDropdownItem(value: 6, label: 'Sides & Extras'),
];

void main() {
  Future<void> pumpDropdown(
    WidgetTester tester, {
    required Widget child,
    Size size = const Size(600, 700),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: Align(alignment: Alignment.topLeft, child: child),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  group('AppDropdown', () {
    testWidgets('shows the selected label and opens on tap', (tester) async {
      await pumpDropdown(
        tester,
        child: SizedBox(
          width: 320,
          child: AppDropdown<int>(
            value: 2,
            hint: 'Select category',
            items: _sixCategories,
            onChanged: (_) {},
          ),
        ),
      );

      // Closed: only the field shows the label.
      expect(find.text('Main Course'), findsOneWidget);
      expect(find.text('Starters'), findsNothing);

      await tester.tap(find.text('Main Course'));
      await tester.pumpAndSettle();

      // Open: every option is listed, the selected one twice (field + row).
      expect(find.text('Starters'), findsOneWidget);
      expect(find.text('Main Course'), findsNWidgets(2));
      expect(find.text('Sides & Extras'), findsOneWidget);
    });

    testWidgets('selecting an option reports it and closes the popup',
        (tester) async {
      int? chosen;
      await pumpDropdown(
        tester,
        child: SizedBox(
          width: 320,
          child: AppDropdown<int>(
            value: 2,
            hint: 'Select category',
            items: _sixCategories,
            onChanged: (v) => chosen = v,
          ),
        ),
      );

      await tester.tap(find.text('Main Course'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Breads'));
      await tester.pumpAndSettle();

      expect(chosen, 3);
      // Popup gone: 'Starters' was only ever in the list.
      expect(find.text('Starters'), findsNothing);
    });

    testWidgets('a search box appears only when searchable', (tester) async {
      await pumpDropdown(
        tester,
        child: SizedBox(
          width: 320,
          child: AppDropdown<int>(
            value: 2,
            hint: 'Select category',
            items: _sixCategories,
            onChanged: (_) {},
          ),
        ),
      );

      await tester.tap(find.text('Main Course'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
    });

    testWidgets('typing narrows the list', (tester) async {
      await pumpDropdown(
        tester,
        child: SizedBox(
          width: 320,
          child: AppDropdown<int>(
            value: 2,
            hint: 'Select category',
            searchable: true,
            items: _sixCategories,
            onChanged: (_) {},
          ),
        ),
      );

      await tester.tap(find.text('Main Course'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'brea');
      await tester.pumpAndSettle();

      expect(find.text('Breads'), findsOneWidget);
      expect(find.text('Starters'), findsNothing);
      expect(find.text('Beverages'), findsNothing);
    });

    testWidgets('a search matching nothing says so', (tester) async {
      await pumpDropdown(
        tester,
        child: SizedBox(
          width: 320,
          child: AppDropdown<int>(
            value: 2,
            hint: 'Select category',
            searchable: true,
            emptyText: 'No category matches',
            items: _sixCategories,
            onChanged: (_) {},
          ),
        ),
      );

      await tester.tap(find.text('Main Course'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'zzzz');
      await tester.pumpAndSettle();

      expect(find.text('No category matches'), findsOneWidget);
    });

    testWidgets('more than five options scroll instead of growing',
        (tester) async {
      await pumpDropdown(
        tester,
        child: SizedBox(
          width: 320,
          child: AppDropdown<int>(
            value: 1,
            hint: 'Select category',
            items: _sixCategories,
            onChanged: (_) {},
          ),
        ),
      );

      await tester.tap(find.text('Starters'));
      await tester.pumpAndSettle();

      // The list is capped at five rows, so the sixth needs a scroll — that
      // cap is the whole point of the control on a long category list.
      final listSize = tester.getSize(find.byType(ListView));
      expect(listSize.height, lessThanOrEqualTo(5 * 44.0 + 12));

      expect(find.byType(Scrollbar), findsOneWidget);
      final scrollable = tester.widget<ListView>(find.byType(ListView));
      expect(scrollable.controller!.position.maxScrollExtent,
          greaterThan(0));
    });

    testWidgets('five or fewer options do not scroll', (tester) async {
      await pumpDropdown(
        tester,
        child: SizedBox(
          width: 320,
          child: AppDropdown<int>(
            value: 1,
            hint: 'Select category',
            items: _sixCategories.take(4).toList(),
            onChanged: (_) {},
          ),
        ),
      );

      await tester.tap(find.text('Starters'));
      await tester.pumpAndSettle();

      final scrollable = tester.widget<ListView>(find.byType(ListView));
      expect(scrollable.controller!.position.maxScrollExtent, 0);
    });

    testWidgets('tapping outside dismisses without choosing', (tester) async {
      var changes = 0;
      await pumpDropdown(
        tester,
        child: SizedBox(
          width: 320,
          child: AppDropdown<int>(
            value: 2,
            hint: 'Select category',
            items: _sixCategories,
            onChanged: (_) => changes++,
          ),
        ),
      );

      await tester.tap(find.text('Main Course'));
      await tester.pumpAndSettle();
      expect(find.text('Starters'), findsOneWidget);

      await tester.tapAt(const Offset(560, 660));
      await tester.pumpAndSettle();

      expect(find.text('Starters'), findsNothing);
      expect(changes, 0);
    });

    testWidgets('a disabled dropdown does not open', (tester) async {
      await pumpDropdown(
        tester,
        child: SizedBox(
          width: 320,
          child: AppDropdown<int>(
            value: 2,
            hint: 'Select category',
            enabled: false,
            items: _sixCategories,
            onChanged: (_) {},
          ),
        ),
      );

      await tester.tap(find.text('Main Course'));
      await tester.pumpAndSettle();
      expect(find.text('Starters'), findsNothing);
    });

    testWidgets('an unset value shows the hint', (tester) async {
      await pumpDropdown(
        tester,
        child: SizedBox(
          width: 320,
          child: AppDropdown<int>(
            value: null,
            hint: 'Select category',
            items: _sixCategories,
            onChanged: (_) {},
          ),
        ),
      );

      expect(find.text('Select category'), findsOneWidget);
    });

    testWidgets('the popup carries the green border the design calls for',
        (tester) async {
      await pumpDropdown(
        tester,
        child: SizedBox(
          width: 320,
          child: AppDropdown<int>(
            value: 2,
            hint: 'Select category',
            items: _sixCategories,
            onChanged: (_) {},
          ),
        ),
      );

      await tester.tap(find.text('Main Course'));
      await tester.pumpAndSettle();

      final decorated = tester
          .widgetList<Container>(find.byType(Container))
          .map((c) => c.decoration)
          .whereType<BoxDecoration>()
          .where((d) => d.border != null);

      expect(
        decorated.any((d) =>
            (d.border as Border).top.color == AppConstants.posGreen),
        isTrue,
        reason: 'expected a green-bordered surface once open',
      );
    });
  });
}
