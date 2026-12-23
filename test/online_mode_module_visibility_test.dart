import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/pos_sections.dart';
import 'package:flutter_frontend/data/business_details_sqlite.dart';
import 'package:flutter_frontend/data/user_sqlite.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/screens/settings_screen.dart';
import 'package:flutter_frontend/screens/terminal_selection_screen.dart';
import 'package:flutter_frontend/screens/user_selection_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/widgets/app_header.dart';
import 'package:flutter_frontend/widgets/offline_mode_dialog.dart';
import 'package:flutter_frontend/widgets/refresh_products_button.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    BusinessDetailsSqlite.inMemoryOnly = true;
    UserSqlite.inMemoryOnly = true;
    BusinessModuleService.instance.resetToDefault();
  });

  tearDown(() {
    BusinessModuleService.instance.resetToDefault();
  });

  group('BusinessModuleConfig module_online_mode defaults & mapping', () {
    test('defaults to true when omitted from map or API payload', () {
      expect(
        BusinessModuleConfig.defaultForBusiness('B01').isOnlineModeEnabled,
        isTrue,
      );
      expect(
        BusinessModuleConfig.fromMap({'business_id': 'B01'}).isOnlineModeEnabled,
        isTrue,
      );
      expect(
        BusinessModuleConfig.fromApi(
          businessData: {'business_id': 'B01'},
          effectiveModules: const {},
        ).isOnlineModeEnabled,
        isTrue,
      );
    });

    test('persists false and true accurately across toMap / fromMap / fromApi', () {
      final disabledApi = BusinessModuleConfig.fromApi(
        businessData: {'business_id': 'B01', 'location_id': 7},
        effectiveModules: const {'module_online_mode': false},
      );
      expect(disabledApi.isOnlineModeEnabled, isFalse);

      final map = disabledApi.toMap();
      expect(map['module_online_mode'], 0);
      expect(BusinessModuleConfig.fromMap(map).isOnlineModeEnabled, isFalse);

      final enabled = disabledApi.copyWith(moduleOnlineMode: true);
      expect(enabled.isOnlineModeEnabled, isTrue);
      expect(enabled.toMap()['module_online_mode'], 1);
      expect(BusinessModuleConfig.fromMap(enabled.toMap()).isOnlineModeEnabled, isTrue);
    });
  });

  group('Online Mode module visibility across the 4 POS UI surfaces', () {
    testWidgets('AppHeader hides only RefreshProductsButton when disabled', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1600, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(businessId: 'B01', moduleOnlineMode: true),
      );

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
      await tester.pump();

      expect(find.byType(RefreshProductsButton), findsOneWidget);
      expect(find.byType(PosModeSwitchPill), findsOneWidget);

      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(businessId: 'B01', moduleOnlineMode: false),
      );
      await tester.pump();

      expect(find.byType(RefreshProductsButton), findsNothing);
      // AppHeader's own Online/Offline switch pill must remain untouched.
      expect(find.byType(PosModeSwitchPill), findsOneWidget);
    });

    testWidgets('TerminalSelectionScreen hides PosModeSwitchPill when disabled', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(businessId: '', moduleOnlineMode: true),
      );

      await tester.pumpWidget(
        const MaterialApp(home: TerminalSelectionScreen()),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(PosModeSwitchPill), findsOneWidget);

      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(businessId: '', moduleOnlineMode: false),
      );
      await tester.pump();

      expect(find.byType(PosModeSwitchPill), findsNothing);
    });

    testWidgets('UserSelectionScreen hides PosModeSwitchPill when disabled', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(businessId: '', moduleOnlineMode: true),
      );

      await tester.pumpWidget(
        const MaterialApp(home: UserSelectionScreen()),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(PosModeSwitchPill), findsOneWidget);

      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(businessId: '', moduleOnlineMode: false),
      );
      await tester.pump();

      expect(find.byType(PosModeSwitchPill), findsNothing);
    });

    testWidgets('SettingsScreen hides Offline Mode Settings option and falls back when disabled', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(businessId: 'B01', moduleOnlineMode: true),
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SettingsScreen(
              initialCategory: SettingsCategory.offlineModeSettings,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('nav_card_offlineModeSettings')), findsOneWidget);
      expect(find.text('Section 4 of 4'), findsOneWidget);

      BusinessModuleService.instance.setMockConfig(
        const BusinessModuleConfig(businessId: 'B01', moduleOnlineMode: false),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('nav_card_offlineModeSettings')), findsNothing);
      expect(find.text('Section 1 of 3'), findsOneWidget);
    });
  });
}
