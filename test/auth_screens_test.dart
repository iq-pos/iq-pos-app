import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/screens/login_screen.dart';
import 'package:flutter_frontend/screens/register_screen.dart';
import 'package:flutter_frontend/widgets/primary_button.dart';

Future<void> _pump(WidgetTester tester, Widget screen, Size size) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(MaterialApp(home: screen));
  await tester.pumpAndSettle();
}

/// The colour of the first [Icon] drawing [icon].
Color? _iconColor(WidgetTester tester, IconData icon) {
  return tester.widget<Icon>(find.byIcon(icon).first).color;
}

Color? _scaffoldColor(WidgetTester tester) {
  return tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('LoginScreen', () {
    testWidgets('sits on the light POS background, not the old dark theme',
        (tester) async {
      await _pump(tester, const LoginScreen(), const Size(1200, 1000));

      expect(_scaffoldColor(tester), AppConstants.posBackground);
      expect(_scaffoldColor(tester), isNot(AppConstants.backgroundDark));
    });

    testWidgets('every input carries a green icon', (tester) async {
      await _pump(tester, const LoginScreen(), const Size(1200, 1000));

      expect(_iconColor(tester, Icons.person_outline_rounded),
          AppConstants.posGreen);
      expect(_iconColor(tester, Icons.lock_outline_rounded),
          AppConstants.posGreen);
    });

    testWidgets('empty fields are rejected before any sign-in attempt',
        (tester) async {
      await _pump(tester, const LoginScreen(), const Size(1200, 1000));

      await tester.tap(find.byType(PrimaryButton));
      await tester.pumpAndSettle();

      expect(find.text('Email or username is required'), findsOneWidget);
      expect(find.text('Password is required'), findsOneWidget);
    });

    testWidgets('the password field starts masked and can be revealed',
        (tester) async {
      await _pump(tester, const LoginScreen(), const Size(1200, 1000));

      bool masked() => tester
          .widget<EditableText>(find.byType(EditableText).at(1))
          .obscureText;

      expect(masked(), isTrue);

      await tester.tap(find.byTooltip('Show password'));
      await tester.pumpAndSettle();

      expect(masked(), isFalse);
    });

    testWidgets('uses iq_logo_transparent_corners asset without green border',
        (tester) async {
      await _pump(tester, const LoginScreen(), const Size(1200, 1000));

      final image = tester.widget<Image>(find.byType(Image).first);
      expect(image.image, isA<AssetImage>());
      expect(
        (image.image as AssetImage).assetName,
        'assets/images/iq_logo_transparent_corners.png',
      );
      final logoContainer = tester.widget<Container>(
        find.ancestor(of: find.byType(Image).first, matching: find.byType(Container)).first,
      );
      final decoration = logoContainer.decoration as BoxDecoration?;
      expect(decoration?.border, isNull);
    });
  });

  group('RegisterScreen', () {
    testWidgets('sits on the light POS background', (tester) async {
      await _pump(tester, const RegisterScreen(), const Size(1000, 1800));

      expect(_scaffoldColor(tester), AppConstants.posBackground);
    });

    testWidgets('every input carries a green icon', (tester) async {
      await _pump(tester, const RegisterScreen(), const Size(1000, 1800));

      for (final icon in [
        Icons.storefront_rounded, // Company Name
        Icons.category_outlined, // Industry
        Icons.alternate_email_rounded, // Username
        Icons.email_outlined, // Email
        Icons.phone_outlined, // Phone
        Icons.lock_outline_rounded, // Password
        Icons.lock_reset_rounded, // Confirm Password
      ]) {
        expect(_iconColor(tester, icon), AppConstants.posGreen,
            reason: 'icon $icon should be green');
      }
    });

    testWidgets('picking an industry shows the selection on the field',
        (tester) async {
      await _pump(tester, const RegisterScreen(), const Size(1000, 1800));

      expect(find.text('Select your industry'), findsOneWidget);

      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Technology').last);
      await tester.pumpAndSettle();

      // The menu is closed and the closed field now reads the chosen industry.
      expect(find.text('Technology'), findsOneWidget);
      expect(find.text('Select your industry'), findsNothing);
    });

    testWidgets('required fields are rejected before any request',
        (tester) async {
      await _pump(tester, const RegisterScreen(), const Size(1000, 1800));

      await tester.tap(find.byType(PrimaryButton));
      await tester.pumpAndSettle();

      expect(find.text('Company name is required'), findsOneWidget);
      expect(find.text('Username is required'), findsOneWidget);
      expect(find.text('Email is required'), findsOneWidget);
      expect(find.text('Phone number is required'), findsOneWidget);
      expect(find.text('Password is required'), findsOneWidget);
    });

    testWidgets('a mismatched confirmation is caught', (tester) async {
      await _pump(tester, const RegisterScreen(), const Size(1000, 1800));

      await tester.enterText(
          find.widgetWithText(TextFormField, 'Minimum 8 characters'),
          'password123');
      await tester.enterText(
          find.widgetWithText(TextFormField, 'Re-enter your password'),
          'password124');
      await tester.pumpAndSettle();

      expect(find.text('Passwords do not match'), findsOneWidget);
    });
  });
}
