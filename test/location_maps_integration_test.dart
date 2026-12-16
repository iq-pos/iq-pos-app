import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/models/location_model.dart';
import 'package:flutter_frontend/screens/account_screen.dart';
import 'package:flutter_frontend/screens/delivery_detail_screen.dart';
import 'package:flutter_frontend/services/account_service.dart';
import 'package:flutter_frontend/services/delivery_service.dart';
import 'package:flutter_frontend/services/location_service.dart';
import 'package:flutter_frontend/services/maps_config_service.dart';
import 'package:flutter_frontend/utils/geo_helper.dart';

http.Response _json(Map<String, dynamic> body, [int status = 200]) =>
    http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    AccountService.instance.client = http.Client();
    LocationService.instance.client = null;
    DeliveryService.instance.client = http.Client();
    MapsConfigService.instance.client = http.Client();
    MapsConfigService.instance.clearCache();
    await LocationService.instance.clearLocation();
  });

  test('GeoHelper rejects null, out-of-range, and (0, 0) coordinates', () {
    expect(GeoHelper.isValidLatLng(null, 77.5), isFalse);
    expect(GeoHelper.isValidLatLng(0.0, 0.0), isFalse);
    expect(GeoHelper.isValidLatLng(91.0, 77.5), isFalse);
    expect(GeoHelper.isValidLatLng(12.9, 181.0), isFalse);
    expect(GeoHelper.isValidLatLng(12.971598, 77.594562), isTrue);
    expect(GeoHelper.parseNullableCoord(' 12.9715 '), 12.9715);
    expect(GeoHelper.parseNullableCoord(''), isNull);
  });

  testWidgets(
    'AccountScreen opens Business Location picker on the right side without hiding Account Settings and saves coordinates',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 1000);
      addTearDown(tester.view.resetPhysicalSize);

      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'test-token',
        AppConstants.prefLocationId: 11,
        AppConstants.prefUser: jsonEncode({
          'id': 7,
          'business_id': 'BIZ1',
          'location_id': 11,
          'username': 'admin',
          'email': 'admin@iqpos.com',
          'company_name': 'IQ Bistro',
          'phone': '9876543210',
          'industry': 'Restaurant',
          'role': 'Admin',
        }),
      });

      await LocationService.instance.saveLocation(
        const LocationModel(
          id: 11,
          businessId: 'BIZ1',
          locationCode: 'MAIN',
          name: 'MG Road Branch',
        ),
      );

      final savedCalls = <Map<String, dynamic>>[];

      AccountService.instance.client = MockClient((req) async {
        if (req.method == 'GET' && req.url.path == '/api/account') {
          return _json({
            'success': true,
            'user': {
              'id': 7,
              'business_id': 'BIZ1',
              'location_id': 11,
              'location_name': 'MG Road Branch',
              'company_name': 'IQ Bistro',
              'username': 'admin',
              'email': 'admin@iqpos.com',
              'phone': '9876543210',
              'industry': 'Restaurant',
              'role': 'Admin',
            },
          });
        }
        return _json({'success': false}, 404);
      });

      LocationService.instance.client = MockClient((req) async {
        if (req.method == 'GET' && req.url.path == '/api/locations/11') {
          return _json({
            'success': true,
            'location': {
              'id': 11,
              'business_id': 'BIZ1',
              'location_code': 'MAIN',
              'name': 'MG Road Branch',
              'latitude': null,
              'longitude': null,
            },
          });
        }
        if (req.method == 'PUT' && req.url.path == '/api/locations/11/coordinates') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          savedCalls.add({
            'headers': req.headers,
            'body': body,
          });
          return _json({
            'success': true,
            'message': 'Business location coordinates saved successfully.',
            'location': {
              'id': 11,
              'business_id': 'BIZ1',
              'location_code': 'MAIN',
              'name': 'MG Road Branch',
              'latitude': body['latitude'],
              'longitude': body['longitude'],
            },
          });
        }
        return _json({'success': false}, 404);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AccountScreen(
              mapBuilder: (initLat, initLng, onSelected) {
                return Center(
                  child: ElevatedButton(
                    onPressed: () => onSelected(12.971599, 77.594563),
                    child: const Text('PICK_TEST_PIN'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Business Location'), findsOneWidget);
      expect(find.text('No restaurant coordinates saved yet.'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'Add Location'), findsOneWidget);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Add Location'));
      await tester.pumpAndSettle();

      // Right-side map opens while Account Settings remains visible on the left
      expect(find.text('Account Information'), findsOneWidget);
      expect(find.text('Select Restaurant Location'), findsOneWidget);

      await tester.tap(find.text('PICK_TEST_PIN'));
      await tester.pump();

      expect(find.text('Selected: 12.971599, 77.594563'), findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save Location'));
      await tester.pumpAndSettle();

      expect(savedCalls, hasLength(1));
      expect(savedCalls.single['body']['latitude'], 12.971599);
      expect(savedCalls.single['body']['longitude'], 77.594563);
      expect(savedCalls.single['headers']['X-Business-Id'], 'BIZ1');
      expect(savedCalls.single['headers']['X-Location-Id'], '11');
      expect(find.text('Saved Coordinates: 12.971599, 77.594563'), findsOneWidget);
    },
  );

  testWidgets(
    'DeliveryDetailScreen View Location opens right-side map with dual coordinates and handles missing coordinates without defaults',
    (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1400, 900);
      addTearDown(tester.view.resetPhysicalSize);

      SharedPreferences.setMockInitialValues({
        AppConstants.prefToken: 'test-token',
        AppConstants.prefLocationId: 11,
      });

      final orderWithBoth = {
        'id': 71,
        'order_number': 'DEL-100071',
        'business_id': 'BIZ1',
        'location_id': 11,
        'restaurant_name': 'MG Road Branch',
        'restaurant_latitude': 12.971599,
        'restaurant_longitude': 77.594563,
        'customer_name': 'Asha',
        'customer_phone': '9876543210',
        'customer_latitude': 12.978369,
        'customer_longitude': 77.640836,
        'delivery_address': 'Indiranagar',
        'delivery_status': 'Accepted',
        'payment_method': 'Cash',
        'payment_status': 'Pending',
        'subtotal': 100.0,
        'delivery_fee': 20.0,
        'tax_amount': 5.0,
        'round_off_amount': 0.0,
        'grand_total': 125.0,
        'order_items': [],
      };

      DeliveryService.instance.client = MockClient((req) async {
        return _json({'success': true, 'order': orderWithBoth});
      });

      double? capturedRestLat;
      double? capturedCustLat;

      await tester.pumpWidget(
        MaterialApp(
          home: DeliveryDetailScreen(
            initialOrder: orderWithBoth,
            embedded: true,
            mapBuilder: (rLat, rLng, cLat, cLng) {
              capturedRestLat = rLat;
              capturedCustLat = cLat;
              return const Center(child: Text('DUAL_MAP_EMBEDDED'));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.widgetWithText(OutlinedButton, 'View Location'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'View Location'));
      await tester.pumpAndSettle();

      expect(find.text('Restaurant & Customer Location Map'), findsOneWidget);
      expect(find.text('DUAL_MAP_EMBEDDED'), findsOneWidget);
      expect(find.text('Delivery Information'), findsOneWidget);
      expect(capturedRestLat, 12.971599);
      expect(capturedCustLat, 12.978369);

      // Now verify unavailable coordinates never open a fake default map
      final orderWithoutCoords = {
        ...orderWithBoth,
        'id': 72,
        'order_number': 'DEL-100072',
        'restaurant_latitude': null,
        'restaurant_longitude': null,
        'customer_latitude': null,
        'customer_longitude': null,
      };

      DeliveryService.instance.client = MockClient((req) async {
        return _json({'success': true, 'order': orderWithoutCoords});
      });

      await tester.pumpWidget(
        MaterialApp(
          home: DeliveryDetailScreen(
            key: const ValueKey('no_coords_order'),
            initialOrder: orderWithoutCoords,
            embedded: true,
            mapBuilder: (_, _, _, _) => const Text('SHOULD_NOT_RENDER'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(OutlinedButton, 'View Location'));
      await tester.pumpAndSettle();

      expect(find.text('Location Coordinates Unavailable'), findsOneWidget);
      expect(find.text('SHOULD_NOT_RENDER'), findsNothing);
    },
  );

  test('MapsConfigService returns empty API key gracefully and supports key-free address search', () async {
    MapsConfigService.instance.client = MockClient((req) async {
      if (req.url.path == '/api/maps/config') {
        return _json({'success': true, 'google_maps_api_key': ''});
      }
      if (req.url.path == '/api/maps/search') {
        return _json({
          'success': true,
          'results': [
            {
              'label': 'MG Road, Bengaluru, India',
              'latitude': 12.9756,
              'longitude': 77.6066,
            },
          ],
        });
      }
      return _json({'success': false}, 404);
    });

    final key = await MapsConfigService.instance.getGoogleMapsApiKey(forceRefresh: true);
    expect(key, isEmpty);

    final results = await MapsConfigService.instance.searchLocations('MG Road');
    expect(results, hasLength(1));
    expect(results.first['label'], 'MG Road, Bengaluru, India');
    expect(results.first['latitude'], 12.9756);
    expect(results.first['longitude'], 77.6066);
  });
}
