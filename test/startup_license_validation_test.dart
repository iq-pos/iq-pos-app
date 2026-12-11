import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_frontend/constants/app_constants.dart';
import 'package:flutter_frontend/data/business_details_sqlite.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/login_screen.dart';
import 'package:flutter_frontend/services/auth_service.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/startup_license_service.dart';
import 'package:flutter_frontend/widgets/license_expired_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LoginScreen.resetStartupPopup();
  });

  group('AuthService License Validation Logic', () {
    test('isLicenseExpired returns correct boolean for past, today, future, null', () {
      final now = DateTime.now();
      final todayStr =
          "${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}";

      final pastDate = now.subtract(const Duration(days: 2));
      final pastStr =
          "${pastDate.year}-${pastDate.month.toString().padLeft(2, '0')}-${pastDate.day.toString().padLeft(2, '0')}";

      final futureDate = now.add(const Duration(days: 10));
      final futureStr =
          "${futureDate.year}-${futureDate.month.toString().padLeft(2, '0')}-${futureDate.day.toString().padLeft(2, '0')}";

      // Past date -> expired
      expect(AuthService.instance.isLicenseExpired(pastStr), isTrue);

      // Today's date -> expired (license runs out ON the expiration day)
      expect(AuthService.instance.isLicenseExpired(todayStr), isTrue);

      // Future date -> NOT expired
      expect(AuthService.instance.isLicenseExpired(futureStr), isFalse);

      // Null or empty -> NOT expired
      expect(AuthService.instance.isLicenseExpired(null), isFalse);
      expect(AuthService.instance.isLicenseExpired(''), isFalse);
    });

    test('updateStoredExpirationDate updates prefUser in SharedPreferences', () async {
      final prefs = await SharedPreferences.getInstance();

      // Seed initial user
      final initialUser = const UserModel(
        id: 1,
        businessId: 'BIZ01',
        username: 'admin',
        email: 'admin@iqpos.com',
        role: 'Admin',
        expirationDate: '2026-01-01',
      );
      await prefs.setString(AppConstants.prefUser, initialUser.toJsonString());

      // Update to new expiration date
      await AuthService.instance.updateStoredExpirationDate('2028-12-31', daysRemaining: 770);

      // Verify updated user
      final updatedUser = await AuthService.instance.getStoredUser();
      expect(updatedUser, isNotNull);
      expect(updatedUser!.expirationDate, '2028-12-31');
      expect(updatedUser.licenseDaysRemaining, 770);
      expect(updatedUser.businessId, 'BIZ01');
      expect(updatedUser.username, 'admin');
    });

    test('logout preserves business ID and expiration date for startup validation', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(AppConstants.prefToken, 'jwt_token_123');

      final user = const UserModel(
        id: 1,
        businessId: 'BIZ01',
        companyName: 'Test Diner',
        username: 'admin',
        email: 'admin@iqpos.com',
        role: 'Admin',
        expirationDate: '2027-05-15',
      );
      await prefs.setString(AppConstants.prefUser, user.toJsonString());

      // Perform logout
      await AuthService.instance.logout();

      // Token is removed -> isLoggedIn is false
      expect(await AuthService.instance.isLoggedIn(), isFalse);

      // Business ID and expiration date are preserved
      final storedUser = await AuthService.instance.getStoredUser();
      expect(storedUser, isNotNull);
      expect(storedUser!.businessId, 'BIZ01');
      expect(storedUser.expirationDate, '2027-05-15');
      expect(storedUser.companyName, 'Test Diner');
    });
  });

  group('StartupLicenseService Validation', () {
    test('detects expired license from stored user', () async {
      final prefs = await SharedPreferences.getInstance();
      final user = const UserModel(
        id: 1,
        businessId: 'BIZ01',
        companyName: 'Test Diner',
        username: 'admin',
        email: 'admin@iqpos.com',
        role: 'Admin',
        expirationDate: '2020-01-01', // Expired in past
      );
      await prefs.setString(AppConstants.prefUser, user.toJsonString());

      final result = await StartupLicenseService.instance.validateStartupLicense();
      expect(result.isExpired, isTrue);
      expect(result.expirationDate, '2020-01-01');
      expect(result.businessName, 'Test Diner');
    });

    test('detects valid license from stored user', () async {
      final prefs = await SharedPreferences.getInstance();
      final user = const UserModel(
        id: 1,
        businessId: 'BIZ01',
        companyName: 'Test Diner',
        username: 'admin',
        email: 'admin@iqpos.com',
        role: 'Admin',
        expirationDate: '2099-12-31', // Future date
      );
      await prefs.setString(AppConstants.prefUser, user.toJsonString());

      final result = await StartupLicenseService.instance.validateStartupLicense();
      expect(result.isExpired, isFalse);
      expect(result.expirationDate, '2099-12-31');
    });

    test('validateStartupLicense calls POS Modules API then Settings API immediately after', () async {
      final prefs = await SharedPreferences.getInstance();
      final user = const UserModel(
        id: 1,
        businessId: 'BIZ01',
        companyName: 'Test Diner',
        username: 'admin',
        email: 'admin@iqpos.com',
        role: 'Admin',
        expirationDate: '2099-12-31',
      );
      await prefs.setString(AppConstants.prefUser, user.toJsonString());

      final callOrder = <String>[];
      final mockClient = MockClient((request) async {
        if (request.url.path.contains('/api/account/modules')) {
          callOrder.add('pos_modules');
          return http.Response(
            jsonEncode({
              'success': true,
              'business': {
                'business_id': 'BIZ01',
                'expiration_date': '2099-12-31',
                'license_days_remaining': 100,
              },
            }),
            200,
          );
        }
        if (request.url.path.contains('/api/settings/sync')) {
          callOrder.add('settings_sync');
          return http.Response(
            jsonEncode({
              'success': true,
              'settings': {'tax_percentage': '5.0'},
              'floors': [],
              'tables': [],
              'payment_methods': [],
              'lan_printers': [],
            }),
            200,
          );
        }
        return http.Response('{"success": true}', 200);
      });

      BusinessModuleService.instance.client = mockClient;
      SettingsService.instance.client = mockClient;
      SettingsService.instance.resetSyncInFlight();

      final result = await StartupLicenseService.instance.validateStartupLicense();
      expect(result.isExpired, isFalse);
      expect(callOrder, equals(['pos_modules', 'settings_sync']));
    });

    test('validateStartupLicense updates local SQLite database with expiration date', () async {
      final prefs = await SharedPreferences.getInstance();
      final user = const UserModel(
        id: 1,
        businessId: 'BIZ_SQLITE',
        companyName: 'Local SQLite Diner',
        username: 'admin',
        email: 'admin@sqlite.com',
        role: 'Admin',
        expirationDate: '2025-01-01',
      );
      await prefs.setString(AppConstants.prefUser, user.toJsonString());

      final mockClient = MockClient((request) async {
        if (request.url.path.contains('/api/account/modules')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'expiration_date': '2030-06-30',
              'business_expiration_date': '2030-06-30',
              'license_days_remaining': 1500,
              'business': {
                'business_id': 'BIZ_SQLITE',
                'company_name': 'Local SQLite Diner',
                'expiration_date': '2030-06-30',
                'business_expiration_date': '2030-06-30',
                'license_days_remaining': 1500,
              },
            }),
            200,
          );
        }
        if (request.url.path.contains('/api/settings/sync')) {
          return http.Response('{"success": true}', 200);
        }
        return http.Response('{"success": true}', 200);
      });

      BusinessModuleService.instance.client = mockClient;
      SettingsService.instance.client = mockClient;
      SettingsService.instance.resetSyncInFlight();

      final result = await StartupLicenseService.instance.validateStartupLicense();
      expect(result.isExpired, isFalse);
      expect(result.expirationDate, '2030-06-30');

      // Verify stored in SQLite
      final localConfig = await BusinessDetailsSqlite.instance.getBusinessDetails('BIZ_SQLITE');
      expect(localConfig, isNotNull);
      expect(localConfig!.expirationDate, '2030-06-30');
    });
  });

  group('LoginScreen License State UI', () {
    testWidgets(
        'displays only license expired popup on startup when expired, without toasts or button modification',
        (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final user = const UserModel(
        id: 1,
        businessId: 'BIZ01',
        companyName: 'Test Restaurant',
        username: 'owner',
        email: 'owner@test.com',
        role: 'Admin',
        expirationDate: '2020-01-01', // Expired
      );
      await prefs.setString(AppConstants.prefUser, user.toJsonString());

      await tester.pumpWidget(
        const MaterialApp(
          home: LoginScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Only the License Expired popup dialog is displayed
      expect(find.byType(LicenseExpiredDialog), findsOneWidget);
      expect(find.text('License Expired'), findsOneWidget);

      // Verify no toast messages (SnackBar) exist
      expect(find.byType(SnackBar), findsNothing);

      // Verify no additional expiration banner exists in the form
      expect(find.textContaining('Login is prevented until the license is renewed'), findsNothing);

      // Dismiss the dialog (tap Close)
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();

      // After dismissing popup, user is back on the clean Login screen
      expect(find.byType(LicenseExpiredDialog), findsNothing);

      // Normal Sign In button is displayed
      expect(find.text('Sign In'), findsOneWidget);

      // License Expired button is completely removed
      expect(find.text('License Expired'), findsNothing);

      // No toast message is displayed
      expect(find.byType(SnackBar), findsNothing);

      // No additional notifications or banners exist
      expect(find.textContaining('Your POS license expired'), findsNothing);
    });

    testWidgets('displays normal sign in button when license is valid', (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final user = const UserModel(
        id: 1,
        businessId: 'BIZ01',
        companyName: 'Test Restaurant',
        username: 'owner',
        email: 'owner@test.com',
        role: 'Admin',
        expirationDate: '2099-12-31', // Valid
      );
      await prefs.setString(AppConstants.prefUser, user.toJsonString());

      await tester.pumpWidget(
        const MaterialApp(
          home: LoginScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Normal Sign In button is present; no popup or banner
      expect(find.byType(LicenseExpiredDialog), findsNothing);
      expect(find.text('Sign In'), findsOneWidget);
      expect(find.text('License Expired'), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets(
        'admin user enters credentials, logs in, and successfully submits renewal request to backend/firebase',
        (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final user = const UserModel(
        id: 1,
        businessId: 'BIZ01',
        companyName: 'Test Restaurant',
        username: 'owner',
        email: 'owner@test.com',
        role: 'Admin',
        expirationDate: '2020-01-01', // Expired
      );
      await prefs.setString(AppConstants.prefUser, user.toJsonString());

      bool renewalEndpointHit = false;
      String? sentRenewalToken;

      AuthService.instance.client = MockClient((request) async {
        if (request.url.path.contains(AppConstants.loginEndpoint)) {
          return http.Response(
            jsonEncode({
              'success': false,
              'code': 'LICENSE_EXPIRED',
              'message': 'License Expired. Please send a renewal request.',
              'can_renew': true,
              'renewal_status': 'None',
              'customer_id': 'CUST-BIZ01',
              'expiration_date': '2020-01-01',
              'business_name': 'Test Restaurant',
              'role': 'Admin',
              'renewal_token': 'jwt_renewal_token_xyz_123',
            }),
            403,
            headers: {'content-type': 'application/json'},
          );
        } else if (request.url.path.contains(AppConstants.renewLicenseEndpoint)) {
          renewalEndpointHit = true;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          sentRenewalToken = body['renewal_token'] as String?;
          return http.Response(
            jsonEncode({
              'success': true,
              'customer_id': 'CUST-BIZ01',
              'message':
                  'Renewal request sent successfully. Please wait for admin approval.',
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('{"success": false}', 404);
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: LoginScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Close startup dialog
      expect(find.byType(LicenseExpiredDialog), findsOneWidget);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(LicenseExpiredDialog), findsNothing);

      // Fill in Admin user details
      await tester.enterText(find.byType(TextFormField).at(0), 'owner');
      await tester.enterText(find.byType(TextFormField).at(1), 'password123');

      // Tap Sign In button (logs in to authenticate and obtain fresh renewal token)
      await tester.tap(find.text('Sign In'));
      await tester.pumpAndSettle();

      // License Expired dialog shows with Renew License button
      expect(find.byType(LicenseExpiredDialog), findsOneWidget);
      expect(find.text('Renew License'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);

      // Tap Renew License button
      await tester.tap(find.text('Renew License'));
      await tester.pumpAndSettle();

      // Verify request was submitted with the valid renewal token
      expect(renewalEndpointHit, isTrue);
      expect(sentRenewalToken, 'jwt_renewal_token_xyz_123');

      // Verify dialog transitioned to success state
      expect(find.textContaining('Renewal request sent successfully'), findsOneWidget);
      expect(find.textContaining('Please wait for admin approval'), findsOneWidget);

      // Verify no "This session can no longer request a renewal" error
      expect(find.textContaining('This session can no longer request a renewal'), findsNothing);
    });
  });
}
