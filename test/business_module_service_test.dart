import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flutter_frontend/data/business_details_sqlite.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('business_details_test_');
    BusinessDetailsSqlite.directoryOverride = tempDir.path;
    await BusinessDetailsSqlite.instance.open();
  });

  tearDown(() async {
    BusinessModuleService.instance.client = http.Client();
    await BusinessDetailsSqlite.instance.clearAll();
    await BusinessDetailsSqlite.instance.closeForTesting();
    BusinessDetailsSqlite.directoryOverride = null;
    BusinessModuleService.instance.resetToDefault();
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('BusinessModuleConfig Model Tests', () {
    test('Default config has Quick Sale enabled and all other 7 modules disabled', () {
      final config = BusinessModuleConfig.defaultForBusiness('001');
      expect(config.businessId, equals('001'));
      expect(config.isQuickSaleEnabled, isTrue);
      expect(config.isDineInEnabled, isFalse);
      expect(config.isAnalyticsEnabled, isFalse);
      expect(config.isPrintersEnabled, isFalse);
      expect(config.isBarcodeEnabled, isFalse);
      expect(config.isEmailConfigEnabled, isFalse);
      expect(config.isStockManagementEnabled, isFalse);
      expect(config.isSmartOrderingEnabled, isFalse);
      expect(config.isSalesCommissionEnabled, isFalse);
    });

    test('Quick Sale getter strictly returns true even if initialized with false', () {
      final config = BusinessModuleConfig(
        businessId: '001',
        moduleQuickSale: false, // Attempted to disable
        updatedAt: DateTime.now(),
      );
      expect(config.isQuickSaleEnabled, isTrue);
    });

    test('SQLite map serialization and deserialization preserves all fields', () {
      final original = BusinessModuleConfig(
        businessId: '001',
        companyName: 'Test Bistro',
        industry: 'Cafe',
        ownerName: 'Alice',
        email: 'alice@bistro.com',
        phone: '1234567890',
        status: 'Active',
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleAnalyticsDashboard: true,
        modulePrinters: false,
        moduleBarcode: true,
        moduleEmailConfiguration: false,
        moduleStockManagement: true,
        moduleSmartOrdering: true,
        moduleSalesCommission: true,
        updatedAt: DateTime.parse('2026-11-20T12:00:00.000Z'),
      );

      final map = original.toMap();
      expect(map['business_id'], equals('001'));
      expect(map['module_dine_in'], equals(1));
      expect(map['module_quick_sale'], equals(1));
      expect(map['module_analytics_dashboard'], equals(1));
      expect(map['module_printers'], equals(0));
      expect(map['module_barcode'], equals(1));
      expect(map['module_email_configuration'], equals(0));
      expect(map['module_stock_management'], equals(1));
      expect(map['module_smart_ordering'], equals(1));
      expect(map['module_sales_commission'], equals(1));

      final restored = BusinessModuleConfig.fromMap(map);
      expect(restored.businessId, equals('001'));
      expect(restored.companyName, equals('Test Bistro'));
      expect(restored.isDineInEnabled, isTrue);
      expect(restored.isQuickSaleEnabled, isTrue);
      expect(restored.isAnalyticsEnabled, isTrue);
      expect(restored.isPrintersEnabled, isFalse);
      expect(restored.isBarcodeEnabled, isTrue);
      expect(restored.isEmailConfigEnabled, isFalse);
      expect(restored.isStockManagementEnabled, isTrue);
      expect(restored.isSmartOrderingEnabled, isTrue);
      expect(restored.isSalesCommissionEnabled, isTrue);
    });

    test('Parses correctly from /api/account/modules API payload', () {
      final apiResponse = {
        'success': true,
        'business': {
          'id': 10,
          'business_id': '001',
          'company_name': 'Pizza Hub',
          'username': 'mario',
          'email': 'mario@pizza.com',
          'phone': '555-1234',
          'industry': 'Pizzeria',
          'status': 'Active',
        },
        'effective_modules': {
          'module_dine_in': true,
          'module_quick_sale': true,
          'module_analytics_dashboard': false,
          'module_printers': true,
          'module_barcode': false,
          'module_email_configuration': true,
          'module_stock_management': false,
          'module_smart_ordering': true,
          'module_sales_commission': true,
        },
      };

      final config = BusinessModuleConfig.fromApi(
        businessData: apiResponse['business'] as Map<String, dynamic>,
        effectiveModules: apiResponse['effective_modules'] as Map<String, dynamic>,
      );

      expect(config.businessId, equals('001'));
      expect(config.companyName, equals('Pizza Hub'));
      expect(config.ownerName, equals('mario'));
      expect(config.isDineInEnabled, isTrue);
      expect(config.isQuickSaleEnabled, isTrue);
      expect(config.isAnalyticsEnabled, isFalse);
      expect(config.isPrintersEnabled, isTrue);
      expect(config.isBarcodeEnabled, isFalse);
      expect(config.isEmailConfigEnabled, isTrue);
      expect(config.isStockManagementEnabled, isFalse);
      expect(config.isSmartOrderingEnabled, isTrue);
      expect(config.isSalesCommissionEnabled, isTrue);
    });
  });

  group('BusinessDetailsSqlite Storage Tests', () {
    test('Can save and retrieve business details from SQLite', () async {
      final config = BusinessModuleConfig(
        businessId: '001',
        companyName: 'Taco Bar',
        industry: 'Mexican',
        ownerName: 'Carlos',
        email: 'carlos@tacobar.com',
        phone: '9998887777',
        status: 'Active',
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleAnalyticsDashboard: true,
        modulePrinters: true,
        moduleBarcode: false,
        moduleEmailConfiguration: false,
        moduleStockManagement: false,
        updatedAt: DateTime.now(),
      );

      await BusinessDetailsSqlite.instance.upsertBusinessDetails(config);

      final retrieved =
          await BusinessDetailsSqlite.instance.getBusinessDetails('001');

      expect(retrieved, isNotNull);
      expect(retrieved!.businessId, equals('001'));
      expect(retrieved.companyName, equals('Taco Bar'));
      expect(retrieved.isDineInEnabled, isTrue);
      expect(retrieved.isQuickSaleEnabled, isTrue);
      expect(retrieved.isAnalyticsEnabled, isTrue);
      expect(retrieved.isPrintersEnabled, isTrue);
      expect(retrieved.isBarcodeEnabled, isFalse);
    });

    test('Upsert updates existing record without creating duplicates', () async {
      final initial = BusinessModuleConfig(
        businessId: '001',
        companyName: 'Cafe One',
        moduleDineIn: false,
        updatedAt: DateTime.now(),
      );
      await BusinessDetailsSqlite.instance.upsertBusinessDetails(initial);

      final updated = initial.copyWith(
        companyName: 'Cafe One Updated',
        moduleDineIn: true,
      );
      await BusinessDetailsSqlite.instance.upsertBusinessDetails(updated);

      final retrieved =
          await BusinessDetailsSqlite.instance.getBusinessDetails('001');

      expect(retrieved!.companyName, equals('Cafe One Updated'));
      expect(retrieved.isDineInEnabled, isTrue);
    });

    test('Tenant isolation: multiple business details remain independent', () async {
      final b1 = BusinessModuleConfig(
        businessId: '001',
        companyName: 'Business One',
        moduleDineIn: true,
        updatedAt: DateTime.now(),
      );
      final b2 = BusinessModuleConfig(
        businessId: '002',
        companyName: 'Business Two',
        moduleDineIn: false,
        modulePrinters: true,
        updatedAt: DateTime.now(),
      );

      await BusinessDetailsSqlite.instance.upsertBusinessDetails(b1);
      await BusinessDetailsSqlite.instance.upsertBusinessDetails(b2);

      final r1 = await BusinessDetailsSqlite.instance.getBusinessDetails('001');
      final r2 = await BusinessDetailsSqlite.instance.getBusinessDetails('002');

      expect(r1!.isDineInEnabled, isTrue);
      expect(r1.isPrintersEnabled, isFalse);
      expect(r2!.isDineInEnabled, isFalse);
      expect(r2.isPrintersEnabled, isTrue);
    });
  });

  group('BusinessModuleService Centralized Management Tests', () {
    test('initializeForSession retrieves from SQLite when record exists', () async {
      final sqliteConfig = BusinessModuleConfig(
        businessId: '001',
        companyName: 'Cached Diner',
        moduleDineIn: true,
        moduleAnalyticsDashboard: true,
        updatedAt: DateTime.now(),
      );
      await BusinessDetailsSqlite.instance.upsertBusinessDetails(sqliteConfig);

      final config =
          await BusinessModuleService.instance.initializeForSession('001');

      expect(config.businessId, equals('001'));
      expect(config.companyName, equals('Cached Diner'));
      expect(BusinessModuleService.instance.isDineInEnabled(), isTrue);
      expect(BusinessModuleService.instance.isAnalyticsEnabled(), isTrue);
      expect(BusinessModuleService.instance.isQuickSaleEnabled(), isTrue);
      expect(BusinessModuleService.instance.isPrintersEnabled(), isFalse);
    });

    test('initializeForSession fetches from API and caches to SQLite when SQLite is empty', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('auth_token', 'mock_jwt_token_123');

      final mockClient = MockClient((request) async {
        if (request.url.path.endsWith('/api/account/modules')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'business': {
                'business_id': '001',
                'company_name': 'Remote Kitchen',
                'status': 'Active',
              },
              'effective_modules': {
                'module_dine_in': false,
                'module_quick_sale': true,
                'module_analytics_dashboard': true,
                'module_printers': true,
                'module_barcode': true,
                'module_email_configuration': false,
                'module_stock_management': true,
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Not found', 404);
      });

      BusinessModuleService.instance.client = mockClient;

      final config =
          await BusinessModuleService.instance.initializeForSession('001');

      expect(config.companyName, equals('Remote Kitchen'));
      expect(BusinessModuleService.instance.isDineInEnabled(), isFalse);
      expect(BusinessModuleService.instance.isQuickSaleEnabled(), isTrue);
      expect(BusinessModuleService.instance.isAnalyticsEnabled(), isTrue);
      expect(BusinessModuleService.instance.isPrintersEnabled(), isTrue);
      expect(BusinessModuleService.instance.isBarcodeEnabled(), isTrue);
      expect(BusinessModuleService.instance.isStockManagementEnabled(), isTrue);
      expect(BusinessModuleService.instance.isEmailConfigEnabled(), isFalse);

      // Verify it was persisted to local SQLite
      final inSqlite =
          await BusinessDetailsSqlite.instance.getBusinessDetails('001');
      expect(inSqlite, isNotNull);
      expect(inSqlite!.companyName, equals('Remote Kitchen'));
      expect(inSqlite.isPrintersEnabled, isTrue);
    });

    test('configNotifier updates reactively when module config changes', () {
      int notifications = 0;
      BusinessModuleService.instance.configNotifier.addListener(() {
        notifications++;
      });

      final newConfig = BusinessModuleConfig(
        businessId: '001',
        moduleDineIn: true,
        moduleBarcode: true,
        updatedAt: DateTime.now(),
      );

      BusinessModuleService.instance.configNotifier.value = newConfig;

      expect(notifications, equals(1));
      expect(BusinessModuleService.instance.isDineInEnabled(), isTrue);
      expect(BusinessModuleService.instance.isBarcodeEnabled(), isTrue);
    });
  });

  group('Offline Module Preservation & Real Disk Persistence Tests', () {
    test('Persists full module and license fields to disk SQLite across close and reopen', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('auth_token', 'mock_jwt_token_123');

      BusinessModuleService.instance.client = MockClient((request) async {
        if (request.url.path.endsWith('/api/account/modules')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'expiration_date': '2030-12-31',
              'license_days_remaining': 1200,
              'is_license_expired': false,
              'business': {
                'business_id': '001',
                'company_name': 'Disk Persisted Bistro',
                'status': 'Active',
              },
              'effective_modules': {
                'module_dine_in': true,
                'module_quick_sale': true,
                'module_analytics_dashboard': true,
                'module_printers': true,
                'module_barcode': true,
                'module_email_configuration': true,
                'module_stock_management': true,
                'module_smart_ordering': true,
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('Not found', 404);
      });

      await BusinessModuleService.instance.refreshFromBackend('001');

      // Simulate full cold app restart: close SQLite (clears _memoryFallback) and reset service
      await BusinessDetailsSqlite.instance.closeForTesting();
      BusinessModuleService.instance.resetToDefault();

      // Now offline (network throws SocketException)
      BusinessModuleService.instance.client = MockClient((_) async {
        throw const SocketException('No internet connection');
      });

      final restored =
          await BusinessModuleService.instance.initializeForSession('001');
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(restored.companyName, equals('Disk Persisted Bistro'));
      expect(restored.licenseDaysRemaining, equals(1200));
      expect(restored.isLicenseExpired, isFalse);
      expect(BusinessModuleService.instance.isDineInEnabled(), isTrue);
      expect(BusinessModuleService.instance.isQuickSaleEnabled(), isTrue);
      expect(BusinessModuleService.instance.isAnalyticsEnabled(), isTrue);
      expect(BusinessModuleService.instance.isPrintersEnabled(), isTrue);
      expect(BusinessModuleService.instance.isBarcodeEnabled(), isTrue);
      expect(BusinessModuleService.instance.isEmailConfigEnabled(), isTrue);
      expect(BusinessModuleService.instance.isStockManagementEnabled(), isTrue);
      expect(BusinessModuleService.instance.isSmartOrderingEnabled(), isTrue);
    });

    test('Retains existing SQLite module configuration when /api/account/modules fails offline or returns errors', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('auth_token', 'mock_jwt_token_123');

      final initial = BusinessModuleConfig(
        businessId: '001',
        companyName: 'Saved Restaurant',
        moduleDineIn: true,
        moduleQuickSale: true,
        moduleAnalyticsDashboard: true,
        modulePrinters: true,
        moduleBarcode: false,
        moduleEmailConfiguration: true,
        moduleStockManagement: true,
        moduleSmartOrdering: true,
        updatedAt: DateTime.now(),
      );
      await BusinessDetailsSqlite.instance.upsertBusinessDetails(initial);
      await BusinessModuleService.instance.initializeForSession('001');

      // 1. Network error (SocketException)
      BusinessModuleService.instance.client = MockClient((_) async {
        throw const SocketException('Network unreachable');
      });
      final netRes = await BusinessModuleService.instance.refreshFromBackend('001');
      expect(netRes, isNull);

      // 2. HTTP 500 server error
      BusinessModuleService.instance.client = MockClient((_) async {
        return http.Response('{"success": false, "message": "Server error"}', 500);
      });
      final serverRes = await BusinessModuleService.instance.refreshFromBackend('001');
      expect(serverRes, isNull);

      // 3. Invalid / empty 200 payload
      BusinessModuleService.instance.client = MockClient((_) async {
        return http.Response('{"success": true}', 200);
      });
      final invalidRes = await BusinessModuleService.instance.refreshFromBackend('001');
      expect(invalidRes, isNull);

      // 4. Malformed JSON
      BusinessModuleService.instance.client = MockClient((_) async {
        return http.Response('not-json', 200);
      });
      final badJsonRes = await BusinessModuleService.instance.refreshFromBackend('001');
      expect(badJsonRes, isNull);

      // Verify SQLite & active notifier still have exact saved modules untouched
      await BusinessDetailsSqlite.instance.closeForTesting();
      final inSqlite =
          await BusinessDetailsSqlite.instance.getBusinessDetails('001');
      expect(inSqlite, isNotNull);
      expect(inSqlite!.isDineInEnabled, isTrue);
      expect(inSqlite.isAnalyticsEnabled, isTrue);
      expect(inSqlite.isPrintersEnabled, isTrue);
      expect(inSqlite.isBarcodeEnabled, isFalse);
      expect(inSqlite.isEmailConfigEnabled, isTrue);
      expect(inSqlite.isStockManagementEnabled, isTrue);
      expect(inSqlite.isSmartOrderingEnabled, isTrue);
      expect(BusinessModuleService.instance.isDineInEnabled(), isTrue);
      expect(BusinessModuleService.instance.isStockManagementEnabled(), isTrue);
    });

    test('Preserves existing module flags when API returns business metadata without effective_modules, and updates when valid effective_modules arrive', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('auth_token', 'mock_jwt_token_123');

      final initial = BusinessModuleConfig(
        businessId: '001',
        companyName: 'Saved Restaurant',
        moduleDineIn: true,
        modulePrinters: true,
        moduleSmartOrdering: true,
        updatedAt: DateTime.now(),
      );
      await BusinessDetailsSqlite.instance.upsertBusinessDetails(initial);

      // Partial response without effective_modules should preserve existing module flags
      BusinessModuleService.instance.client = MockClient((request) async {
        if (request.url.path.endsWith('/api/account/modules')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'expiration_date': '2031-01-01',
              'business': {
                'business_id': '001',
                'company_name': 'Saved Restaurant',
              },
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final partialRes = await BusinessModuleService.instance.refreshFromBackend('001');
      expect(partialRes, isNotNull);
      expect(partialRes!.isDineInEnabled, isTrue);
      expect(partialRes.isPrintersEnabled, isTrue);
      expect(partialRes.isSmartOrderingEnabled, isTrue);
      expect(partialRes.expirationDate, equals('2031-01-01'));

      // Valid response with updated effective_modules replaces SQLite module config
      BusinessModuleService.instance.client = MockClient((request) async {
        if (request.url.path.endsWith('/api/account/modules')) {
          return http.Response(
            jsonEncode({
              'success': true,
              'business': {
                'business_id': '001',
                'company_name': 'Saved Restaurant',
              },
              'effective_modules': {
                'module_dine_in': false,
                'module_quick_sale': true,
                'module_analytics_dashboard': true,
                'module_printers': false,
                'module_barcode': true,
                'module_email_configuration': false,
                'module_stock_management': false,
                'module_smart_ordering': false,
              },
            }),
            200,
          );
        }
        return http.Response('Not found', 404);
      });

      final updatedRes = await BusinessModuleService.instance.refreshFromBackend('001');
      expect(updatedRes, isNotNull);

      await BusinessDetailsSqlite.instance.closeForTesting();
      final fromDisk = await BusinessDetailsSqlite.instance.getBusinessDetails('001');
      expect(fromDisk!.isDineInEnabled, isFalse);
      expect(fromDisk.isAnalyticsEnabled, isTrue);
      expect(fromDisk.isBarcodeEnabled, isTrue);
      expect(fromDisk.isPrintersEnabled, isFalse);
    });
  });
}
