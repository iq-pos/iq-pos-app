import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constants/app_constants.dart';
import '../data/business_details_sqlite.dart';
import '../models/business_module_config.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'location_service.dart';

/// Centralized service for managing active POS module configuration and business profile state.
///
/// Provides reactive access through [configNotifier] and helper methods for module checks:
/// - [isDineInEnabled]
/// - [isQuickSaleEnabled] (always returns true)
/// - [isAnalyticsEnabled]
/// - [isPrintersEnabled]
/// - [isBarcodeEnabled]
/// - [isEmailConfigEnabled]
/// - [isStockManagementEnabled]
/// - [isSmartOrderingEnabled]
/// - [isSalesCommissionEnabled]
class BusinessModuleService {
  BusinessModuleService._();
  static final BusinessModuleService instance = BusinessModuleService._();

  static const Duration _networkTimeout = Duration(seconds: 12);
  static const List<String> _knownModuleKeys = [
    'module_dine_in',
    'module_quick_sale',
    'module_analytics_dashboard',
    'module_printers',
    'module_barcode',
    'module_email_configuration',
    'module_stock_management',
    'module_smart_ordering',
    'module_sales_commission',
    'module_product_tax',
    'module_location_map',
    'module_online_mode',
    'module_food_delivery',
  ];

  static bool _hasAnyModuleKey(Map<String, dynamic>? map) {
    if (map == null || map.isEmpty) return false;
    return _knownModuleKeys.any(map.containsKey);
  }

  /// HTTP client used for fetching module details. Swappable in unit tests.
  @visibleForTesting
  http.Client client = http.Client();

  /// Central notifier holding the current session's active module configuration.
  final ValueNotifier<BusinessModuleConfig> configNotifier =
      ValueNotifier<BusinessModuleConfig>(
    BusinessModuleConfig.defaultForBusiness(''),
  );

  /// Convenient getter for the current immutable configuration snapshot.
  BusinessModuleConfig get currentConfig => configNotifier.value;

  // ── Helper methods for module visibility ──────────────────

  /// True if Dine-In (and floor plan / dine-in orders) is enabled.
  bool isDineInEnabled() => configNotifier.value.isDineInEnabled;

  /// Quick Sale is core to the POS and CANNOT be disabled — strictly always returns true.
  bool isQuickSaleEnabled() => true;

  /// True if Analytics Dashboard is enabled.
  bool isAnalyticsEnabled() => configNotifier.value.isAnalyticsEnabled;

  /// True if Printers management is enabled.
  bool isPrintersEnabled() => configNotifier.value.isPrintersEnabled;

  /// True if Barcode Scanner is enabled.
  bool isBarcodeEnabled() => configNotifier.value.isBarcodeEnabled;

  /// True if Email Configuration is enabled.
  bool isEmailConfigEnabled() => configNotifier.value.isEmailConfigEnabled;

  /// True if Stock Management is enabled.
  bool isStockManagementEnabled() => configNotifier.value.isStockManagementEnabled;

  /// True if Smart Ordering is enabled.
  bool isSmartOrderingEnabled() => configNotifier.value.isSmartOrderingEnabled;

  /// True if Sales Commission is enabled.
  bool isSalesCommissionEnabled() => configNotifier.value.isSalesCommissionEnabled;

  /// True if Business Allowed permission for Product-Based Tax is enabled.
  bool isProductTaxEnabled() => configNotifier.value.isProductTaxEnabled;

  /// True if Location & Maps (Google Maps pins, route view, navigation) is enabled.
  bool isLocationMapEnabled() => configNotifier.value.isLocationMapEnabled;

  /// True if the Online Mode module is enabled for the active business location.
  bool isOnlineModeEnabled() => configNotifier.value.isOnlineModeEnabled;

  /// True if the Food Delivery sidebar option is enabled for the active business location.
  bool isFoodDeliveryEnabled() => configNotifier.value.isFoodDeliveryEnabled;

  // ── Login & Session Initialization Workflow ───────────────

  /// Initializes module configuration during user login or cold app start:
  ///
  /// 1. Checks whether business details already exist in the local SQLite database.
  /// 2. If available, immediately retrieves saved module configuration from SQLite
  ///    and populates [configNotifier]. An asynchronous refresh is kicked off if online.
  /// 3. If no business details are available locally, fetches the latest configuration
  ///    from the API, saves it to SQLite, and updates [configNotifier].
  /// 4. Stores the retrieved module configuration locally so that it remains accessible
  ///    throughout the session even when offline.
  Future<BusinessModuleConfig> initializeForSession(
    String businessId, {
    int? locationId,
  }) async {
    if (businessId.isEmpty) {
      return configNotifier.value;
    }

    final effectiveLocId =
        locationId ?? LocationService.instance.currentLocationId ?? 0;
    // Step 1 & 2: Check SQLite first (fall back to location_id = 0 when a branch-specific row isn't cached yet)
    final localConfig =
        await BusinessDetailsSqlite.instance.getBusinessDetails(
          businessId,
          locationId: effectiveLocId,
        ) ??
        (effectiveLocId > 0
            ? await BusinessDetailsSqlite.instance.getBusinessDetails(
                businessId,
                locationId: 0,
              )
            : null);

    if (localConfig != null) {
      configNotifier.value = localConfig;
      // Trigger background update if online to keep SQLite synced with latest Admin changes.
      // When offline or if the API fails, SQLite and configNotifier remain untouched.
      if (!AppModeController.instance.isOfflineMode) {
        unawaited(
          _fetchAndSaveFromApi(businessId, locationIdOverride: locationId),
        );
      }
      return localConfig;
    }

    // Strict Mode-Based Execution: skip backend calls in Offline Mode.
    if (AppModeController.instance.isOfflineMode) {
      if (configNotifier.value.businessId == businessId &&
          configNotifier.value.locationId == effectiveLocId) {
        return configNotifier.value;
      }
      final defaultConfig = BusinessModuleConfig.defaultForBusiness(
        businessId,
        locationId: effectiveLocId,
      );
      configNotifier.value = defaultConfig;
      return defaultConfig;
    }

    // Step 3: No local SQLite details available; fetch from API and save to SQLite
    final remoteConfig = await _fetchAndSaveFromApi(
      businessId,
      locationIdOverride: locationId,
    );
    if (remoteConfig != null) {
      configNotifier.value = remoteConfig;
      return remoteConfig;
    }

    // Preserve in-memory configuration for the same business+location if already loaded
    if (configNotifier.value.businessId == businessId &&
        configNotifier.value.locationId == effectiveLocId) {
      return configNotifier.value;
    }

    // Fallback default if completely offline on first launch
    final defaultConfig = BusinessModuleConfig.defaultForBusiness(
      businessId,
      locationId: effectiveLocId,
    );
    configNotifier.value = defaultConfig;
    return defaultConfig;
  }

  /// Explicitly refreshes the module configuration from the backend and updates SQLite.
  ///
  /// When offline or when the API fails / returns invalid data, existing SQLite
  /// module data is preserved untouched.
  Future<BusinessModuleConfig?> refreshFromBackend(
    String businessId, {
    int? locationId,
  }) async {
    final remote = await _fetchAndSaveFromApi(
      businessId,
      locationIdOverride: locationId,
    );
    if (remote != null) return remote;

    final effectiveLocId =
        locationId ?? LocationService.instance.currentLocationId ?? 0;
    if (businessId.isNotEmpty &&
        (configNotifier.value.businessId != businessId ||
            configNotifier.value.locationId != effectiveLocId)) {
      final localConfig = await BusinessDetailsSqlite.instance.getBusinessDetails(
        businessId,
        locationId: effectiveLocId,
      );
      if (localConfig != null) {
        configNotifier.value = localConfig;
      }
    }
    return null;
  }

  /// Internal helper to query API, persist to SQLite only on valid success, and update [configNotifier].
  Future<BusinessModuleConfig?> _fetchAndSaveFromApi(
    String businessId, {
    int? locationIdOverride,
  }) async {
    if (AppModeController.instance.isOfflineMode) return null;
    final trimmedBizId = businessId.trim();
    final activeLocId =
        locationIdOverride ?? LocationService.instance.currentLocationId;
    final effectiveLocId = activeLocId ?? 0;
    http.Response response;
    try {
      final token = await AuthService.instance.getToken();
      final hasToken = token != null && token.isNotEmpty;
      if (!hasToken && trimmedBizId.isEmpty) return null;

      final qParams = <String>[
        if (trimmedBizId.isNotEmpty)
          'business_id=${Uri.encodeComponent(trimmedBizId)}',
        if (activeLocId != null && activeLocId > 0)
          'location_id=$activeLocId',
      ];
      final queryStr = qParams.isNotEmpty ? '?${qParams.join('&')}' : '';
      final uri =
          Uri.parse('${AppConstants.baseUrl}${AppConstants.accountModulesEndpoint}$queryStr');

      final headers = AppConstants.authedHeaders(
        token: hasToken ? token : null,
        businessId: trimmedBizId.isNotEmpty ? trimmedBizId : null,
        locationId: activeLocId,
      );

      response = await client.get(
        uri,
        headers: headers,
      ).timeout(_networkTimeout);
    } catch (e) {
      // Network error / no internet / timeout: retain SQLite & current state untouched.
      debugPrint('BusinessModuleService API fetch error (preserving SQLite): $e');
      return null;
    }

    if (response.statusCode == 200) {
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is! Map<String, dynamic> || decoded['success'] != true) {
          return null;
        }

        final rawBusiness = decoded['business'];
        final rawEff = decoded['effective_modules'];
        final businessData = rawBusiness is Map<String, dynamic>
            ? rawBusiness
            : <String, dynamic>{};
        final eff = rawEff is Map<String, dynamic>
            ? rawEff
            : <String, dynamic>{};

        final hasModuleFlags =
            _hasAnyModuleKey(eff) || _hasAnyModuleKey(businessData);
        final apiBizId = businessData['business_id']?.toString().trim() ?? '';
        final resolvedBizId = apiBizId.isNotEmpty ? apiBizId : trimmedBizId;

        if (resolvedBizId.isEmpty) return null;
        if (trimmedBizId.isNotEmpty &&
            apiBizId.isNotEmpty &&
            apiBizId != trimmedBizId) {
          return null;
        }
        if (businessData.isEmpty && !hasModuleFlags) {
          return null;
        }

        // Update existing locally stored expiration date in SharedPreferences and SQLite
        final expDate = decoded['expiration_date']?.toString() ??
            decoded['business_expiration_date']?.toString() ??
            businessData['expiration_date']?.toString() ??
            businessData['business_expiration_date']?.toString();
        final daysRem = (decoded['license_days_remaining'] ??
            businessData['license_days_remaining']) as num?;
        final expired = decoded['is_license_expired'] == true ||
            businessData['is_license_expired'] == true ||
            (expDate != null && AuthService.instance.isLicenseExpired(expDate));

        if (expDate != null) {
          await AuthService.instance.updateStoredExpirationDate(
            expDate,
            daysRemaining: daysRem?.toInt(),
          );
        }

        final mergedBiz = <String, dynamic>{
          ...businessData,
          'business_id': resolvedBizId,
          if (!businessData.containsKey('location_id') && activeLocId != null && activeLocId > 0)
            'location_id': activeLocId,
          'expiration_date': ?expDate,
          'license_days_remaining': ?daysRem,
          'is_license_expired': expired,
        };

        BusinessModuleConfig config;
        if (hasModuleFlags) {
          config = BusinessModuleConfig.fromApi(
            businessData: mergedBiz,
            effectiveModules: eff,
          );
        } else {
          // Response has business/license metadata without module flags:
          // preserve any existing SQLite module configuration instead of overwriting with false.
          final existingLocal = await BusinessDetailsSqlite.instance.getBusinessDetails(
            resolvedBizId,
            locationId: effectiveLocId,
          );
          if (existingLocal != null) {
            config = existingLocal.copyWith(
              companyName: (mergedBiz['company_name']?.toString().isNotEmpty ?? false)
                  ? mergedBiz['company_name'].toString()
                  : null,
              expirationDate: expDate ?? existingLocal.expirationDate,
              licenseDaysRemaining:
                  daysRem?.toInt() ?? existingLocal.licenseDaysRemaining,
              isLicenseExpired: expired,
              updatedAt: DateTime.now(),
            );
          } else if (expDate != null || apiBizId.isNotEmpty) {
            config = BusinessModuleConfig.fromApi(
              businessData: mergedBiz,
              effectiveModules: eff,
            );
          } else {
            return null;
          }
        }

        // Persist to local SQLite only after validating API response
        await BusinessDetailsSqlite.instance.upsertBusinessDetails(
          config,
          locationId: config.locationId > 0 ? config.locationId : effectiveLocId,
        );

        // Update active reactive state
        configNotifier.value = config;
        return config;
      } catch (e) {
        debugPrint('BusinessModuleService response parse error (preserving SQLite): $e');
        return null;
      }
    }

    // Only try legacy /api/account fallback when /api/account/modules endpoint is missing (404),
    // never on 5xx server failures or auth errors, and only update SQLite if module flags exist.
    if (response.statusCode != 404) {
      return null;
    }

    // Fallback: Try /api/account endpoint
    try {
      final token = await AuthService.instance.getToken();
      if (token != null && token.isNotEmpty) {
        final uri = Uri.parse('${AppConstants.baseUrl}${AppConstants.accountEndpoint}');
        final fallbackHeaders = AppConstants.authedHeaders(
          token: token,
          businessId: trimmedBizId.isNotEmpty ? trimmedBizId : null,
          locationId: activeLocId,
        );
        final fallbackRes = await client.get(
          uri,
          headers: fallbackHeaders,
        ).timeout(_networkTimeout);

        if (fallbackRes.statusCode == 200) {
          final body = jsonDecode(fallbackRes.body);
          if (body is Map<String, dynamic> &&
              body['success'] == true &&
              body['user'] is Map<String, dynamic>) {
            final userMap = body['user'] as Map<String, dynamic>;
            final userBizId = userMap['business_id']?.toString().trim() ?? '';
            final userEff = userMap['effective_modules'] is Map<String, dynamic>
                ? userMap['effective_modules'] as Map<String, dynamic>
                : null;
            if (userBizId.isEmpty) return null;
            if (trimmedBizId.isNotEmpty && userBizId != trimmedBizId) {
              return null;
            }
            if (!_hasAnyModuleKey(userEff) && !_hasAnyModuleKey(userMap)) {
              return null;
            }

            final expDate = userMap['expiration_date']?.toString();
            final daysRem = userMap['license_days_remaining'] as num?;
            if (expDate != null) {
              await AuthService.instance.updateStoredExpirationDate(
                expDate,
                daysRemaining: daysRem?.toInt(),
              );
            }

            final config = BusinessModuleConfig.fromApi(businessData: userMap);

            await BusinessDetailsSqlite.instance.upsertBusinessDetails(
              config,
              locationId: config.locationId > 0 ? config.locationId : effectiveLocId,
            );
            configNotifier.value = config;
            return config;
          }
        }
      }
    } catch (e) {
      debugPrint('BusinessModuleService fallback account fetch error (preserving SQLite): $e');
    }

    return null;
  }

  /// Directly updates SQLite and reactive state (e.g. from local tests or settings update).
  Future<void> updateConfig(BusinessModuleConfig config) async {
    await BusinessDetailsSqlite.instance.upsertBusinessDetails(config);
    configNotifier.value = config;
  }

  /// Resets notifier back to default state (e.g. upon user logout).
  void resetToDefault() {
    configNotifier.value = BusinessModuleConfig.defaultForBusiness('');
  }

  /// Injects a mock configuration directly into [configNotifier] for widget tests.
  @visibleForTesting
  void setMockConfig(BusinessModuleConfig config) {
    configNotifier.value = config;
  }
}
