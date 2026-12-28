import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/screens/main_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets(
    'CloseSaleRestrictedDialog renders high-contrast text under dark theme, terminal badge, and dismisses on OK and Close',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(useMaterial3: true),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const CloseSaleRestrictedDialog(
                      terminalName: 'POS-2',
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Close Sale Restricted'), findsOneWidget);
      expect(find.text('Sub-Terminal · POS-2'), findsOneWidget);
      expect(
        find.text(
          'Close Sale can only be performed from the Primary Terminal, which owns the physical cash drawer.',
        ),
        findsOneWidget,
      );
      expect(
        find.text(
          'Please switch to the Primary Terminal to count the cash drawer and close the current shift.',
        ),
        findsOneWidget,
      );

      // Verify explicit dark text color prevents dark-theme white-on-white bleed
      final titleWidget = tester.widget<Text>(find.text('Close Sale Restricted'));
      expect(titleWidget.style?.color, AppConstants.posTextDark);

      await tester.tap(find.widgetWithText(ElevatedButton, 'OK'));
      await tester.pumpAndSettle();
      expect(find.text('Close Sale Restricted'), findsNothing);

      // Re-open and dismiss with top-right close button
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.text('Close Sale Restricted'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
