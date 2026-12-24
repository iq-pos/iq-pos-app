import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/location_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/account_screen.dart';
import 'package:flutter_frontend/screens/delivery_detail_screen.dart';
import 'package:flutter_frontend/screens/delivery_screen.dart';
import 'package:flutter_frontend/services/account_service.dart';
import 'package:flutter_frontend/services/app_mode_controller.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/delivery_service.dart';
import 'package:flutter_frontend/services/location_service.dart';
import 'package:flutter_frontend/widgets/delivery_route_map_dialog.dart';
import 'package:flutter_frontend/widgets/google_map_webview.dart';
import 'package:flutter_frontend/widgets/smart_order_qr_dialog.dart';

const _user = UserModel(
  id: 10,
  businessId: '500',
  companyName: 'Map Test Kitchen',
  username: 'admin_map',
  email: 'admin@maptest.pos',
  phone: '9876543210',
  industry: 'Restaurant',
  role: 'Admin',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AppConstants.prefToken: 'jwt-map',
      AppConstants.prefUser: _user.toJsonString(),
      AppConstants.prefLocationId: 7,
    });
    await AppModeController.instance.setOnlineMode();
    BusinessModuleService.instance.configNotifier.value =
        BusinessModuleConfig.defaultForBusiness('500', locationId: 7);
    GoogleMapWebView.testBuilderOverride = (_) =>
        const Center(child: Text('MOCK_GOOGLE_MAP_WEBVIEW'));
  });

  tearDown(() async {
    GoogleMapWebView.testBuilderOverride = null;
    LocationService.instance.client = null;
    DeliveryService.instance.client = http.Client();
    AccountService.instance.client = http.Client();
    await LocationService.instance.clearLocation(clearPersistent: true);
  });

  test('LocationModel parses and serializes coordinates and hasCoordinates', () {
    final loc = LocationModel.fromJson({
      'id': 7,
      'business_id': '500',
      'name': 'Main Kitchen',
      'latitude': 13.0827,
      'longitude': 80.2707,
      'place_id': 'ChIJ123',
      'formatted_address': 'Chennai, TN, India',
    });
    expect(loc.hasCoordinates, isTrue);
    expect(loc.latitude, closeTo(13.0827, 0.0001));
    expect(loc.longitude, closeTo(80.2707, 0.0001));
    expect(loc.placeId, 'ChIJ123');
    expect(loc.formattedAddress, 'Chennai, TN, India');

    final roundTrip = LocationModel.fromJsonString(loc.toJsonString());
    expect(roundTrip.hasCoordinates, isTrue);
    expect(roundTrip.formattedAddress, 'Chennai, TN, India');
  });

  testWidgets('AccountScreen shows Add Location button and opens embedded map dialog', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final loc = const LocationModel(
      id: 7,
      businessId: '500',
      name: 'Main Kitchen',
    );
    await LocationService.instance.saveLocation(loc);

    AccountService.instance.client = MockClient((req) async {
      return http.Response(
        jsonEncode({'success': true, 'user': _user.toJson()}),
        200,
      );
    });

    BusinessModuleService.instance.configNotifier.value =
        BusinessModuleConfig.defaultForBusiness('500', locationId: 7).copyWith(
          moduleLocationMap: true,
        );

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: AccountScreen())));
    await tester.pumpAndSettle();

    expect(find.text('Business Location'), findsOneWidget);
    expect(find.text('Add Location'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('account_add_location_btn')));
    await tester.tap(find.byKey(const Key('account_add_location_btn')));
    await tester.pumpAndSettle();

    expect(find.text('Add Business Location'), findsOneWidget);
    expect(find.text('MOCK_GOOGLE_MAP_WEBVIEW'), findsOneWidget);
  });

  testWidgets('DeliveryRouteMapDialog displays distance, ETA, and embedded route map', (tester) async {
    DeliveryService.instance.client = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'success': true,
          'order_id': 42,
          'order_number': 'DEL-42001',
          'distance_meters': 4200,
          'distance_text': '4.2 km',
          'duration_seconds': 840,
          'duration_text': '14 mins',
          'polyline': 'abc123',
          'origin': {'latitude': 13.08, 'longitude': 80.27, 'label': 'Main Kitchen'},
          'destination': {'latitude': 13.09, 'longitude': 80.29, 'label': 'Maya'},
        }),
        200,
      );
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DeliveryRouteMapDialog(
            orderId: 42,
            orderNumber: 'DEL-42001',
            customerName: 'Maya',
            deliveryAddress: '12 Anna Salai',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Delivery Route — DEL-42001'), findsOneWidget);
    expect(find.text('4.2 km'), findsOneWidget);
    expect(find.text('14 mins'), findsOneWidget);
    expect(find.text('MOCK_GOOGLE_MAP_WEBVIEW'), findsOneWidget);
  });

  testWidgets('DeliveryRouteMapDialog shows helpful message when business coordinates are missing', (tester) async {
    DeliveryService.instance.client = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'success': false,
          'code': 'MISSING_BUSINESS_LOCATION',
          'message': 'Business location coordinates are not set. Go to Account -> Add Location to save your restaurant location.',
        }),
        422,
      );
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DeliveryRouteMapDialog(
            orderId: 43,
            orderNumber: 'DEL-42002',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Account -> Add Location'), findsOneWidget);
    expect(find.text('MOCK_GOOGLE_MAP_WEBVIEW'), findsNothing);
  });

  testWidgets('AccountScreen hides Business Location card when module_location_map is OFF (default)', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await LocationService.instance.saveLocation(const LocationModel(
      id: 7,
      businessId: '500',
      name: 'Main Kitchen',
    ));

    AccountService.instance.client = MockClient((req) async {
      return http.Response(
        jsonEncode({'success': true, 'user': _user.toJson()}),
        200,
      );
    });

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: AccountScreen())));
    await tester.pumpAndSettle();

    expect(find.text('Business Location'), findsNothing);
    expect(find.byKey(const Key('account_add_location_btn')), findsNothing);
  });

  testWidgets('DeliveryScreen hides View Location when module_location_map is OFF and shows when ON', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    DeliveryService.instance.client = MockClient((req) async {
      if (req.url.path.contains('/api/delivery/partners')) {
        return http.Response(jsonEncode({'success': true, 'partners': []}), 200);
      }
      return http.Response(
        jsonEncode({
          'success': true,
          'orders': [
            {
              'id': 101,
              'order_number': 'DEL-101',
              'delivery_status': 'Pending',
              'payment_status': 'Paid',
              'payment_method': 'UPI',
              'grand_total': 450,
              'customer_name': 'Maya',
              'customer_phone': '9876543210',
              'delivery_address': '12 Anna Salai',
              'items': [],
            },
          ],
        }),
        200,
      );
    });

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DeliveryScreen())));
    await tester.pumpAndSettle();

    expect(find.text('View Location'), findsNothing);

    BusinessModuleService.instance.configNotifier.value =
        BusinessModuleConfig.defaultForBusiness('500', locationId: 7).copyWith(
          moduleLocationMap: true,
        );
    await tester.pumpAndSettle();

    expect(find.text('View Location'), findsOneWidget);
  });

  testWidgets('DeliveryDetailScreen hides View Location when module_location_map is OFF and shows when ON', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final order = <String, dynamic>{
      'id': 102,
      'order_number': 'DEL-102',
      'delivery_status': 'Accepted',
      'payment_status': 'Paid',
      'payment_method': 'Cash',
      'grand_total': 320,
      'subtotal': 320,
      'customer_name': 'Arjun',
      'customer_phone': '9000000001',
      'delivery_address': '45 MG Road',
      'items': [],
    };

    DeliveryService.instance.client = MockClient((req) async {
      return http.Response(jsonEncode({'success': true, 'order': order, 'partners': []}), 200);
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeliveryDetailScreen(initialOrder: order),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('delivery_detail_view_location_btn')), findsNothing);

    BusinessModuleService.instance.configNotifier.value =
        BusinessModuleConfig.defaultForBusiness('500', locationId: 7).copyWith(
          moduleLocationMap: true,
        );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('delivery_detail_view_location_btn')), findsOneWidget);
  });

  testWidgets('DeliveryScreen shows Print QR on the right side of Refresh with the new Smart Order delivery URL', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await LocationService.instance.saveLocation(const LocationModel(
      id: 7,
      businessId: '500',
      name: 'Main Kitchen',
    ));

    DeliveryService.instance.client = MockClient((req) async {
      if (req.url.path.contains('/api/delivery/partners')) {
        return http.Response(jsonEncode({'success': true, 'partners': []}), 200);
      }
      return http.Response(jsonEncode({'success': true, 'orders': []}), 200);
    });

    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: DeliveryScreen())));
    await tester.pumpAndSettle();

    final refreshFinder = find.text('Refresh');
    final printQrFinder = find.byKey(const Key('delivery_print_qr_btn'));
    expect(refreshFinder, findsOneWidget);
    expect(printQrFinder, findsOneWidget);
    // Print QR must sit to the right of Refresh.
    expect(
      tester.getTopLeft(printQrFinder).dx,
      greaterThan(tester.getTopLeft(refreshFinder).dx),
    );

    await tester.tap(printQrFinder);
    await tester.pumpAndSettle();

    // First shows selection popup with Customer Delivery and Delivery Partner.
    expect(find.byKey(const Key('delivery_qr_option_customer')), findsOneWidget);
    expect(find.byKey(const Key('delivery_qr_option_partner')), findsOneWidget);
    expect(find.text('Customer Delivery'), findsOneWidget);
    expect(find.text('Delivery Partner'), findsOneWidget);

    // 1. Selecting Customer Delivery shows existing customer delivery QR.
    await tester.tap(find.byKey(const Key('delivery_qr_option_customer')));
    await tester.pumpAndSettle();

    expect(find.text('Food Delivery · Smart Ordering QR'), findsOneWidget);
    final customerQr = tester.widget<QrCodeView>(find.byType(QrCodeView));
    expect(
      customerQr.data,
      'https://smart-ordering.iqpos.in/?delivery=&business_id=500&location_id=7',
    );

    // Close QR popup and open Print QR again.
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    await tester.tap(printQrFinder);
    await tester.pumpAndSettle();

    // 2. Selecting Delivery Partner shows the Delivery Partner portal QR.
    await tester.tap(find.byKey(const Key('delivery_qr_option_partner')));
    await tester.pumpAndSettle();

    expect(find.text('Delivery Partner · Website QR'), findsOneWidget);
    final partnerQr = tester.widget<QrCodeView>(find.byType(QrCodeView));
    expect(
      partnerQr.data,
      'https://smart-ordering.iqpos.in/delivery-partner/500/7',
    );
    expect(find.text('Print QR Playcard'), findsOneWidget);

    // Close and verify Cancel dismisses selection dialog without opening QR popup.
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(printQrFinder);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(QrCodeView), findsNothing);
  });
}
