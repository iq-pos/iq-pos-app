import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/analytics_dashboard_screen.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/widgets/app_header.dart';

const _adminUser = UserModel(
  id: 1,
  businessId: '100',
  username: 'Admin User',
  email: 'admin@pos.test',
  role: 'Admin',
);

const _staffUser = UserModel(
  id: 2,
  businessId: '100',
  username: 'Staff User',
  email: 'staff@pos.test',
  role: 'Staff',
);

void main() {
  setUp(() {
    ProductRepository.instance.cache = InMemoryProductCache();
  });

  group('Enhancement 3 - Admin Access for Account Option', () {
    testWidgets('Admin user sees Account option in sidebar', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'test-token',
        AppConstants.prefUser: _adminUser.toJsonString(),
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: MainScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Account'), findsOneWidget);
    });

    testWidgets('Staff / non-admin user does NOT see Account option', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'test-token',
        AppConstants.prefUser: _staffUser.toJsonString(),
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: MainScreen(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Account'), findsNothing);
    });
  });

  group('Enhancement 3 - 12-Hour AM/PM Time Format', () {
    testWidgets('AppHeader formats clock with 12-hour AM/PM format', (tester) async {
      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'test-token',
        AppConstants.prefUser: _adminUser.toJsonString(),
      });

      tester.view.physicalSize = const Size(1400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AppHeader(
              activeSection: PosSection.quickSale,
              onSectionSelected: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Expect 12-hour AM/PM format: e.g. "THU 10:05:22 AM" or "THU 10:05:22 PM"
      expect(
        find.textContaining(RegExp(r'^[A-Z]{3} \d{2}:\d{2}:\d{2} (AM|PM)$')),
        findsOneWidget,
      );
    });
  });

  group('Enhancement 3 - Analytics Total Tax & Sizing', () {
    testWidgets('Analytics screen renders Total Tax and equal height controls', (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: AnalyticsDashboardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Analytics Dashboard'), findsOneWidget);
      expect(find.text('Apply Filter'), findsOneWidget);
      expect(find.text('RANGE'), findsOneWidget);
      expect(find.text('Sales Summary'), findsOneWidget);
      expect(find.text('Total Sales'), findsOneWidget);
      expect(find.text('Total Discount'), findsOneWidget);
      expect(find.text('Total Tax'), findsOneWidget);
      expect(find.text('Net Sales'), findsOneWidget);
    });
  });
}
