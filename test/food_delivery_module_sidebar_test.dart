import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/business_details_sqlite.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    BusinessDetailsSqlite.inMemoryOnly = true;
    BusinessModuleService.instance.resetToDefault();
  });

  tearDown(() {
    BusinessModuleService.instance.resetToDefault();
  });

  test('BusinessModuleConfig module_food_delivery defaults to true and round-trips accurately', () {
    expect(BusinessModuleConfig.defaultForBusiness('B01').isFoodDeliveryEnabled, isTrue);
    expect(BusinessModuleConfig.fromMap({'business_id': 'B01'}).isFoodDeliveryEnabled, isTrue);
    expect(
      BusinessModuleConfig.fromApi(businessData: {'business_id': 'B01'}).isFoodDeliveryEnabled,
      isTrue,
    );

    final disabled = BusinessModuleConfig.fromApi(
      businessData: {'business_id': 'B01', 'location_id': 2},
      effectiveModules: const {'module_food_delivery': false},
    );
    expect(disabled.isFoodDeliveryEnabled, isFalse);
    expect(disabled.toMap()['module_food_delivery'], 0);
    expect(BusinessModuleConfig.fromMap(disabled.toMap()).isFoodDeliveryEnabled, isFalse);
  });

  testWidgets('MainScreen sidebar shows Delivery when enabled and hides it when disabled', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    BusinessModuleService.instance.setMockConfig(
      const BusinessModuleConfig(businessId: 'B01', moduleFoodDelivery: true),
    );

    await tester.pumpWidget(
      const MaterialApp(home: MainScreen()),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Delivery'), findsOneWidget);

    BusinessModuleService.instance.setMockConfig(
      const BusinessModuleConfig(businessId: 'B01', moduleFoodDelivery: false),
    );
    await tester.pump();

    expect(find.text('Delivery'), findsNothing);

    BusinessModuleService.instance.setMockConfig(
      const BusinessModuleConfig(businessId: 'B01', moduleFoodDelivery: true),
    );
    await tester.pump();

    expect(find.text('Delivery'), findsOneWidget);
  });
}
