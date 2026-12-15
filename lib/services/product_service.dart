import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../constants/app_constants.dart';
import '../models/category_model.dart';
import '../models/modifier_model.dart';
import '../models/product_model.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'cash_float_service.dart';
import 'terminal_service.dart';

/// Result of checking whether this terminal has pending product updates
/// recorded in `product_sync_tracking` and validating the Cash Register status.
class ProductSyncStatus {
  final bool syncRequired;
  final int pendingCount;
  final List<int> pendingProductIds;
  final List<int> pendingModifierIds;
  final List<int> pendingModifierSetIds;
  final String? message;
  final bool reachable;
  final bool isRegisterOpen;
  final String? registerStatus;
  final Map<String, dynamic>? cashRegisterData;
  final String? failureReason;

  const ProductSyncStatus({
    required this.syncRequired,
    this.pendingCount = 0,
    this.pendingProductIds = const [],
    this.pendingModifierIds = const [],
    this.pendingModifierSetIds = const [],
    this.message,
    this.reachable = true,
    this.isRegisterOpen = true,
    this.registerStatus,
    this.cashRegisterData,
    this.failureReason,
  });

  const ProductSyncStatus.notRequired({
    bool reachable = true,
    bool isRegisterOpen = true,
    String? registerStatus,
    Map<String, dynamic>? cashRegisterData,
    String? failureReason,
  }) : this(
          syncRequired: false,
          reachable: reachable,
          isRegisterOpen: isRegisterOpen,
          registerStatus: registerStatus,
          cashRegisterData: cashRegisterData,
          failureReason: failureReason,
        );

  bool get hasModifierUpdates =>
      pendingModifierIds.isNotEmpty || pendingModifierSetIds.isNotEmpty;
}

/// Thrown when an ordering or payment action detects updated products in the
/// Admin Panel via `checkSyncStatus`. Carries the pending product IDs so the POS
/// can synchronize only those specific products and their images.
class ProductSyncRequiredException implements Exception {
  final String message;
  final List<int> pendingProductIds;
  final List<int> pendingModifierIds;
  final List<int> pendingModifierSetIds;
  final int pendingCount;

  ProductSyncRequiredException({
    required this.message,
    this.pendingProductIds = const [],
    this.pendingModifierIds = const [],
    this.pendingModifierSetIds = const [],
    this.pendingCount = 1,
  });

  bool get hasModifierUpdates =>
      pendingModifierIds.isNotEmpty || pendingModifierSetIds.isNotEmpty;

  /// Parses an HTTP 409 / `PRODUCT_SYNC_REQUIRED` response body into a typed
  /// [ProductSyncRequiredException] carrying pending product, modifier, and
  /// modifier set IDs. Returns null for unrelated failures.
  static ProductSyncRequiredException? tryFromResponseMap(
    Map<String, dynamic> body, {
    String? fallbackMessage,
  }) {
    final code = body['code']?.toString() ?? body['error_code']?.toString() ?? '';
    final msg = body['message']?.toString() ?? '';
    final isSync = code == 'PRODUCT_SYNC_REQUIRED' ||
        body['sync_required'] == true ||
        msg.toLowerCase().contains('out of sync') ||
        msg.toLowerCase().contains('updated in the admin panel');
    if (!isSync) return null;

    List<int> parseIds(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .map((e) => int.tryParse('$e'))
          .whereType<int>()
          .where((id) => id > 0)
          .toList(growable: false);
    }

    final pIds = parseIds(body['pending_product_ids']);
    final mIds = parseIds(body['pending_modifier_ids']);
    final sIds = parseIds(body['pending_modifier_set_ids']);
    final total = pIds.length + mIds.length + sIds.length;
    final count = AppConstants.parseInt(
      body['pending_count'],
      total > 0 ? total : 1,
    );

    return ProductSyncRequiredException(
      message: msg.isNotEmpty
          ? msg
          : (fallbackMessage ??
              'Some products or modifiers have been updated in the Admin Panel. Please synchronize before proceeding.'),
      pendingProductIds: pIds,
      pendingModifierIds: mIds,
      pendingModifierSetIds: sIds,
      pendingCount: count,
    );
  }

  @override
  String toString() => message;
}

/// Result of `GET /api/products/sync-delta?terminal_id=<id>` containing ONLY
/// newly added, modified, and deleted products/modifiers/sets pending for this terminal.
class ProductSyncDelta {
  final bool success;
  final bool unsupported;
  final bool hasChanges;
  final String? serverTime;
  final List<ProductModel> upsertedProducts;
  final List<int> deletedProductIds;
  final List<int> syncedProductIds;
  final List<ModifierModel> upsertedModifiers;
  final List<int> deletedModifierIds;
  final List<int> syncedModifierIds;
  final List<ModifierSetModel> upsertedModifierSets;
  final List<int> deletedModifierSetIds;
  final List<int> syncedModifierSetIds;
  final List<CategoryModel> categories;
  final String? error;

  const ProductSyncDelta._({
    required this.success,
    this.unsupported = false,
    this.hasChanges = false,
    this.serverTime,
    this.upsertedProducts = const [],
    this.deletedProductIds = const [],
    this.syncedProductIds = const [],
    this.upsertedModifiers = const [],
    this.deletedModifierIds = const [],
    this.syncedModifierIds = const [],
    this.upsertedModifierSets = const [],
    this.deletedModifierSetIds = const [],
    this.syncedModifierSetIds = const [],
    this.categories = const [],
    this.error,
  });

  const ProductSyncDelta.ok({
    required bool hasChanges,
    String? serverTime,
    List<ProductModel> upsertedProducts = const [],
    List<int> deletedProductIds = const [],
    List<int> syncedProductIds = const [],
    List<ModifierModel> upsertedModifiers = const [],
    List<int> deletedModifierIds = const [],
    List<int> syncedModifierIds = const [],
    List<ModifierSetModel> upsertedModifierSets = const [],
    List<int> deletedModifierSetIds = const [],
    List<int> syncedModifierSetIds = const [],
    List<CategoryModel> categories = const [],
  }) : this._(
          success: true,
          hasChanges: hasChanges,
          serverTime: serverTime,
          upsertedProducts: upsertedProducts,
          deletedProductIds: deletedProductIds,
          syncedProductIds: syncedProductIds,
          upsertedModifiers: upsertedModifiers,
          deletedModifierIds: deletedModifierIds,
          syncedModifierIds: syncedModifierIds,
          upsertedModifierSets: upsertedModifierSets,
          deletedModifierSetIds: deletedModifierSetIds,
          syncedModifierSetIds: syncedModifierSetIds,
          categories: categories,
        );

  const ProductSyncDelta.unsupported()
      : this._(success: false, unsupported: true);

  const ProductSyncDelta.failed(String message)
      : this._(success: false, error: message);
}

class ProductService {
  ProductService._();
  static final ProductService instance = ProductService._();

  /// Overridable for tests; defaults to a plain client.
  ///
  /// Every request goes through this, writes included. Add and update used the
  /// top-level `http` functions instead, which left the two calls that can be
  /// *rejected* by the server — a duplicate SKU is the live example — as the
  /// only ones no test could reach.
  @visibleForTesting
  http.Client client = http.Client();

  Future<String> _resolveBusinessId(String? businessId) async {
    if (businessId != null && businessId.trim().isNotEmpty) {
      return businessId.trim();
    }
    try {
      final user = await AuthService.instance.getStoredUser();
      if (user?.businessId != null && user!.businessId.trim().isNotEmpty) {
        return user.businessId.trim();
      }
    } catch (_) {}
    return '';
  }

  Future<Map<String, String>> _buildHeaders({
    bool json = false,
    int? terminalId,
    String? businessId,
  }) async {
    String? token;
    try {
      token = await AuthService.instance.getToken();
    } catch (_) {}
    final tid = terminalId ?? TerminalService.instance.current?.id;
    final bId = await _resolveBusinessId(businessId);
    final locId = await AuthService.instance.getLocationId();
    return {
      ...(json ? AppConstants.jsonHeaders : AppConstants.apiHeaders),
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      if (tid != null && tid > 0) 'X-Terminal-Id': '$tid',
      if (bId.isNotEmpty) 'X-Business-Id': bId,
      if (locId != null && locId > 0) 'X-Location-Id': '$locId',
    };
  }

  // ── Get Products ──
  ///
  /// Always includes the business ID (`business_id` query param and `X-Business-Id`
  /// header) and active POS terminal ID when selected.
  Future<Map<String, dynamic>> getProducts({
    int page = 1,
    int limit = 40,
    String search = '',
    String status = '',
    String categoryId = '',
    DateTime? updatedSince,
    int? terminalId,
    String? businessId,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Server product fetch is unavailable in Offline Mode.',
        'products': <ProductModel>[],
        'stats': InventoryStats(),
      };
    }
    try {
      final tid = terminalId ?? TerminalService.instance.current?.id;
      final effectiveBizId = await _resolveBusinessId(businessId);
      final locId = await AuthService.instance.getLocationId();
      final since = updatedSince == null
          ? ''
          : '&updated_since=${Uri.encodeComponent(updatedSince.toUtc().toIso8601String())}';
      final termParam = (tid != null && tid > 0) ? '&terminal_id=$tid' : '';
      final bizParam = effectiveBizId.isNotEmpty
          ? '&business_id=${Uri.encodeComponent(effectiveBizId)}'
          : '';
      final locParam = (locId != null && locId > 0) ? '&location_id=$locId' : '';
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/products?page=$page&limit=$limit&search=${Uri.encodeComponent(search)}&status=$status&category_id=$categoryId$since$termParam$bizParam$locParam',
      );

      final response = await client
          .get(uri, headers: await _buildHeaders(terminalId: tid, businessId: effectiveBizId))
          .timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);

      if (body['success'] == true) {
        final rawList = body['products'] as List<dynamic>? ?? [];
        final products =
            rawList.map((item) => ProductModel.fromJson(item as Map<String, dynamic>)).toList();

        final statsJson = body['stats'] as Map<String, dynamic>?;
        final stats = statsJson != null ? InventoryStats.fromJson(statsJson) : InventoryStats();

        return {
          'success': true,
          'products': products,
          'pagination': body['pagination'] ?? {},
          'stats': stats,
        };
      } else {
        return {
          ...body,
          'products': <ProductModel>[],
          'stats': InventoryStats(),
        };
      }
    } catch (e) {
      return ApiErrorHelper.fromException(
        e,
        extra: {
          'products': <ProductModel>[],
          'stats': InventoryStats(),
        },
      );
    }
  }

  /// Checks `product_sync_tracking` on the backend for this terminal/business before
  /// proceeding to payment (Dine-In Kitchen In / Complete Order, Quick Sale
  /// Pending Order / Complete Order).
  Future<ProductSyncStatus> checkSyncStatus({int? terminalId, String? businessId}) async {
    if (AppModeController.instance.isOfflineMode) {
      return const ProductSyncStatus.notRequired();
    }
    final tid = terminalId ?? TerminalService.instance.current?.id;
    final effectiveBizId = await _resolveBusinessId(businessId);
    if ((tid == null || tid <= 0) && effectiveBizId.isEmpty) {
      return const ProductSyncStatus.notRequired();
    }

    try {
      final locId = await AuthService.instance.getLocationId();
      final queryParams = <String>[];
      if (tid != null && tid > 0) {
        queryParams.add('terminal_id=$tid');
      }
      if (effectiveBizId.isNotEmpty) {
        queryParams.add('business_id=${Uri.encodeComponent(effectiveBizId)}');
      }
      if (locId != null && locId > 0) {
        queryParams.add('location_id=$locId');
      }
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/products/sync-status?${queryParams.join('&')}',
      );
      final response = await client
          .get(uri, headers: await _buildHeaders(terminalId: tid, businessId: effectiveBizId))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        return const ProductSyncStatus.notRequired(
          reachable: false,
          failureReason: 'server_error',
        );
      }
      final body = jsonDecode(response.body);
      if (body is! Map || body['success'] != true) {
        return const ProductSyncStatus.notRequired(
          reachable: false,
          failureReason: 'server_error',
        );
      }

      final rawIds = body['pending_product_ids'] as List<dynamic>? ?? const [];
      final ids = rawIds
          .map((e) => int.tryParse('$e'))
          .whereType<int>()
          .toList(growable: false);
      final rawModIds = body['pending_modifier_ids'] as List<dynamic>? ?? const [];
      final modIds = rawModIds
          .map((e) => int.tryParse('$e'))
          .whereType<int>()
          .toList(growable: false);
      final rawSetIds = body['pending_modifier_set_ids'] as List<dynamic>? ?? const [];
      final setIds = rawSetIds
          .map((e) => int.tryParse('$e'))
          .whereType<int>()
          .toList(growable: false);
      final count = AppConstants.parseInt(
        body['pending_count'],
        ids.length + modIds.length + setIds.length,
      );
      final required = body['sync_required'] == true || count > 0;

      final cashReg = (body['cashRegister'] is Map ? body['cashRegister'] as Map : null) ??
          (body['cash_register'] is Map ? body['cash_register'] as Map : null);

      bool isRegOpen = true;
      String? regStatus;
      Map<String, dynamic>? cashRegisterData;
      if (cashReg != null) {
        cashRegisterData = Map<String, dynamic>.from(cashReg);
        isRegOpen = cashRegisterData['isOpen'] == true ||
            cashRegisterData['status']?.toString().toLowerCase() == 'open';
        regStatus = cashRegisterData['status']?.toString() ?? (isRegOpen ? 'Open' : 'Closed');

        // Automatically update locally stored Cash Register status using API response
        CashFloatService.instance.updateRegisterStatusFromSync(cashRegisterData);
      }

      return ProductSyncStatus(
        syncRequired: required,
        pendingCount: count,
        pendingProductIds: ids,
        pendingModifierIds: modIds,
        pendingModifierSetIds: setIds,
        message: body['message']?.toString(),
        reachable: true,
        isRegisterOpen: isRegOpen,
        registerStatus: regStatus,
        cashRegisterData: cashRegisterData,
      );
    } catch (e) {
      debugPrint('Product sync status check error: $e');
      final isOffline = ApiErrorHelper.isOfflineException(e);
      return ProductSyncStatus.notRequired(
        reachable: false,
        failureReason: isOffline ? 'offline' : 'server_error',
      );
    }
  }

  /// Fetches a single product by ID from `GET /api/products/:id`.
  Future<ProductModel?> getProduct(int id, {String? businessId}) async {
    if (AppModeController.instance.isOfflineMode) return null;
    final effectiveBizId = await _resolveBusinessId(businessId);
    try {
      final bizParam = effectiveBizId.isNotEmpty
          ? '?business_id=${Uri.encodeComponent(effectiveBizId)}'
          : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/products/$id$bizParam');
      final tid = TerminalService.instance.current?.id;
      final response = await client
          .get(uri, headers: await _buildHeaders(terminalId: tid, businessId: effectiveBizId))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;
      final body = jsonDecode(response.body);
      final productMap = (body is Map && body['product'] is Map)
          ? body['product']
          : (body is Map && body['data'] is Map ? body['data'] : null);
      if (body is Map && body['success'] == true && productMap is Map) {
        return ProductModel.fromJson(Map<String, dynamic>.from(productMap));
      }
      return null;
    } catch (e) {
      debugPrint('Error fetching product $id: $e');
      return null;
    }
  }

  /// Fetches ONLY newly added, updated, and deleted products pending for this
  /// terminal from `GET /api/products/sync-delta?terminal_id=<id>`.
  Future<ProductSyncDelta> fetchSyncDelta({int? terminalId, String? businessId}) async {
    if (AppModeController.instance.isOfflineMode) {
      return const ProductSyncDelta.unsupported();
    }
    final tid = terminalId ?? TerminalService.instance.current?.id;
    final effectiveBizId = await _resolveBusinessId(businessId);
    if ((tid == null || tid <= 0) && effectiveBizId.isEmpty) {
      return const ProductSyncDelta.unsupported();
    }

    try {
      final locId = await AuthService.instance.getLocationId();
      final queryParams = <String>[];
      if (tid != null && tid > 0) queryParams.add('terminal_id=$tid');
      if (effectiveBizId.isNotEmpty) queryParams.add('business_id=${Uri.encodeComponent(effectiveBizId)}');
      if (locId != null && locId > 0) queryParams.add('location_id=$locId');
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/products/sync-delta?${queryParams.join('&')}',
      );
      final response = await client
          .get(uri, headers: await _buildHeaders(terminalId: tid, businessId: effectiveBizId))
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 404) {
        return const ProductSyncDelta.unsupported();
      }
      final body = ApiErrorHelper.fromHttpResponse(response);
      if (response.statusCode != 200 || body['success'] != true) {
        return ProductSyncDelta.failed(
          body['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
        );
      }

      final upsertedRaw = body['upserted_products'] as List<dynamic>? ?? const [];
      final upserted = upsertedRaw
          .whereType<Map>()
          .map((m) => ProductModel.fromJson(Map<String, dynamic>.from(m)))
          .toList(growable: false);

      final deletedRaw = body['deleted_product_ids'] as List<dynamic>? ?? const [];
      final deletedIds = deletedRaw
          .map((e) => int.tryParse('$e'))
          .whereType<int>()
          .toList(growable: false);

      final syncedRaw = body['synced_product_ids'] as List<dynamic>? ?? const [];
      final syncedIds = syncedRaw
          .map((e) => int.tryParse('$e'))
          .whereType<int>()
          .toList(growable: false);

      final categoriesRaw = body['categories'] as List<dynamic>? ?? const [];
      final categories = categoriesRaw
          .whereType<Map>()
          .map((m) => CategoryModel.fromJson(Map<String, dynamic>.from(m)))
          .toList(growable: false);

      final upsertedModRaw = body['upserted_modifiers'] as List<dynamic>? ?? const [];
      final upsertedMods = upsertedModRaw
          .whereType<Map>()
          .map((m) => ModifierModel.fromJson(Map<String, dynamic>.from(m)))
          .where((m) => m.id > 0)
          .toList(growable: false);
      final deletedModIds = (body['deleted_modifier_ids'] as List<dynamic>? ?? const [])
          .map((e) => int.tryParse('$e'))
          .whereType<int>()
          .toList(growable: false);
      final syncedModIds = (body['synced_modifier_ids'] as List<dynamic>? ?? const [])
          .map((e) => int.tryParse('$e'))
          .whereType<int>()
          .toList(growable: false);

      final upsertedSetRaw = body['upserted_modifier_sets'] as List<dynamic>? ?? const [];
      final upsertedSets = upsertedSetRaw
          .whereType<Map>()
          .map((s) => ModifierSetModel.fromJson(Map<String, dynamic>.from(s)))
          .where((s) => s.id > 0)
          .toList(growable: false);
      final deletedSetIds = (body['deleted_modifier_set_ids'] as List<dynamic>? ?? const [])
          .map((e) => int.tryParse('$e'))
          .whereType<int>()
          .toList(growable: false);
      final syncedSetIds = (body['synced_modifier_set_ids'] as List<dynamic>? ?? const [])
          .map((e) => int.tryParse('$e'))
          .whereType<int>()
          .toList(growable: false);

      return ProductSyncDelta.ok(
        hasChanges: body['has_changes'] == true ||
            upserted.isNotEmpty ||
            deletedIds.isNotEmpty ||
            syncedIds.isNotEmpty ||
            upsertedMods.isNotEmpty ||
            deletedModIds.isNotEmpty ||
            syncedModIds.isNotEmpty ||
            upsertedSets.isNotEmpty ||
            deletedSetIds.isNotEmpty ||
            syncedSetIds.isNotEmpty,
        serverTime: body['server_time']?.toString(),
        upsertedProducts: upserted,
        deletedProductIds: deletedIds,
        syncedProductIds: syncedIds,
        upsertedModifiers: upsertedMods,
        deletedModifierIds: deletedModIds,
        syncedModifierIds: syncedModIds,
        upsertedModifierSets: upsertedSets,
        deletedModifierSetIds: deletedSetIds,
        syncedModifierSetIds: syncedSetIds,
        categories: categories,
      );
    } catch (e) {
      final isOffline = ApiErrorHelper.isOfflineException(e);
      return ProductSyncDelta.failed(
        isOffline
            ? ApiErrorHelper.internetUnavailableMessage
            : ApiErrorHelper.somethingWentWrongMessage,
      );
    }
  }

  /// Fetch the full active/non-deleted Modifier & Modifier Set catalog bundle
  /// (`GET /api/modifiers/sync-bundle`) for initial full catalog sync.
  Future<ModifierSyncBundle?> getModifierSyncBundle({String? businessId}) async {
    if (AppModeController.instance.isOfflineMode) {
      return const ModifierSyncBundle();
    }
    final effectiveBizId = await _resolveBusinessId(businessId);
    if (effectiveBizId.isEmpty) return const ModifierSyncBundle();

    try {
      final locId = await AuthService.instance.getLocationId();
      final locParam = (locId != null && locId > 0) ? '?location_id=$locId' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/modifiers/sync-bundle$locParam');
      final response = await client
          .get(uri, headers: await _buildHeaders(businessId: effectiveBizId))
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 404) {
        return const ModifierSyncBundle();
      }
      if (response.statusCode != 200) {
        return null;
      }
      final body = jsonDecode(response.body);
      if (body is! Map || body['success'] != true) return null;

      final mods = (body['modifiers'] as List<dynamic>? ?? const [])
          .whereType<Map>()
          .map((m) => ModifierModel.fromJson(Map<String, dynamic>.from(m)))
          .where((m) => m.id > 0)
          .toList(growable: false);

      final sets = (body['modifier_sets'] as List<dynamic>? ?? const [])
          .whereType<Map>()
          .map((s) => ModifierSetModel.fromJson(Map<String, dynamic>.from(s)))
          .where((s) => s.id > 0)
          .toList(growable: false);

      return ModifierSyncBundle(
        modifiers: mods,
        modifierSets: sets,
        serverTime: body['server_time']?.toString(),
      );
    } catch (e) {
      debugPrint('getModifierSyncBundle error: $e');
      return null;
    }
  }

  /// Confirms to the backend that THIS terminal has successfully fetched the
  /// latest products & modifiers from the API AND updated its local SQLite table.
  /// Removes ONLY this terminal's ID from `product_sync_tracking`.
  Future<bool> acknowledgeSync({
    int? terminalId,
    String? businessId,
    List<int>? productIds,
    List<int>? modifierIds,
    List<int>? modifierSetIds,
    String? syncedBefore,
  }) async {
    if (AppModeController.instance.isOfflineMode) return false;
    final tid = terminalId ?? TerminalService.instance.current?.id;
    final effectiveBizId = await _resolveBusinessId(businessId);
    if ((tid == null || tid <= 0) && effectiveBizId.isEmpty) return true;

    try {
      final hasExplicit =
          (productIds != null && productIds.isNotEmpty) ||
          (modifierIds != null && modifierIds.isNotEmpty) ||
          (modifierSetIds != null && modifierSetIds.isNotEmpty);

      final locId = await AuthService.instance.getLocationId();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/products/sync-ack');
      final response = await client
          .post(
            uri,
            headers: await _buildHeaders(json: true, terminalId: tid, businessId: effectiveBizId),
            body: jsonEncode({
              if (tid != null && tid > 0) 'terminal_id': tid,
              if (effectiveBizId.isNotEmpty) 'business_id': effectiveBizId,
              if (locId != null && locId > 0) 'location_id': locId,
              if (hasExplicit) 'product_ids': productIds ?? const <int>[],
              if (hasExplicit) 'modifier_ids': modifierIds ?? const <int>[],
              if (hasExplicit) 'modifier_set_ids': modifierSetIds ?? const <int>[],
              if (syncedBefore != null && syncedBefore.trim().isNotEmpty)
                'synced_before': syncedBefore.trim(),
            }),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return false;
      final body = jsonDecode(response.body);
      return body is Map && body['success'] == true;
    } catch (e) {
      debugPrint('Product sync ack failed: $e');
      return false;
    }
  }

  // ── Get Category-Filtered Products (Dedicated Category-Wise Filter API) ──
  Future<Map<String, dynamic>> getCategoryFilteredProducts({
    String categoryId = 'all',
    int page = 1,
    int limit = 40,
    String search = '',
    String status = '',
    String productType = '',
    String? businessId,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Server product fetch is unavailable in Offline Mode.',
        'products': <ProductModel>[],
      };
    }
    try {
      final effectiveBizId = await _resolveBusinessId(businessId);
      final locId = await AuthService.instance.getLocationId();
      final catParam = categoryId.isEmpty ? 'all' : Uri.encodeComponent(categoryId);
      final searchParam = search.isEmpty ? '' : '&search=${Uri.encodeComponent(search)}';
      final statusParam = status.isEmpty ? '' : '&status=${Uri.encodeComponent(status)}';
      final typeParam = productType.isEmpty ? '' : '&product_type=${Uri.encodeComponent(productType)}';
      final bizParam = effectiveBizId.isNotEmpty
          ? '&business_id=${Uri.encodeComponent(effectiveBizId)}'
          : '';
      final locParam = (locId != null && locId > 0) ? '&location_id=$locId' : '';

      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/category-products?category_id=$catParam&page=$page&limit=$limit$searchParam$statusParam$typeParam$bizParam$locParam',
      );

      final response = await client
          .get(uri, headers: await _buildHeaders(businessId: effectiveBizId))
          .timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);

      if (body['success'] == true) {
        final rawList = body['products'] as List<dynamic>? ?? [];
        final products =
            rawList.map((item) => ProductModel.fromJson(item as Map<String, dynamic>)).toList();

        final statsJson = body['stats'] as Map<String, dynamic>?;
        final stats = statsJson != null ? InventoryStats.fromJson(statsJson) : InventoryStats();

        return {
          'success': true,
          'selected_category': body['selected_category'],
          'products': products,
          'pagination': body['pagination'] ?? {},
          'categories': body['categories'] ?? [],
          'stats': stats,
        };
      } else {
        return {
          ...body,
          'products': <ProductModel>[],
          'stats': InventoryStats(),
        };
      }
    } catch (e) {
      return ApiErrorHelper.fromException(
        e,
        extra: {
          'products': <ProductModel>[],
          'stats': InventoryStats(),
        },
      );
    }
  }

  // ── Add Product ──
  Future<Map<String, dynamic>> addProduct({
    required String name,
    String? subtitle,
    int? categoryId,
    String? sku,
    String? brand,
    required double price,
    int? stock,
    bool trackStock = false,
    bool labelPrinterEnabled = false,
    String status = 'Active',
    String? imageUrl,
    String productType = 'normal',
    String? businessId,
    List<Map<String, dynamic>>? modifiers,
    List<int>? comboItemIds,
    String? servingStartDate,
    String? servingEndDate,
    String? servingStartTime,
    String? servingEndTime,
    String? servingDays,
    int? servingSequence,
    bool includeServingSchedule = false,
    bool? productTaxEnabled,
    String? productTaxType,
    int? productTaxId,
    int? productTaxGroupId,
    String? productTaxName,
    double? productTaxPercentage,
    bool includeProductTax = false,
    bool? hasVariations,
    List<Map<String, dynamic>>? variationAttributes,
    List<Map<String, dynamic>>? variations,
  }) async {
    try {
      final tid = TerminalService.instance.current?.id;
      final effectiveBizId = await _resolveBusinessId(businessId);
      final locId = await AuthService.instance.getLocationId();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/products');
      final hasScheduleField = includeServingSchedule ||
          servingStartDate != null ||
          servingEndDate != null ||
          servingStartTime != null ||
          servingEndTime != null ||
          servingDays != null ||
          servingSequence != null;
      final hasProductTaxField = includeProductTax || productTaxEnabled != null;
      final response = await client
          .post(
            uri,
            headers: await _buildHeaders(json: true, terminalId: tid, businessId: effectiveBizId),
            body: jsonEncode({
              if (effectiveBizId.isNotEmpty) 'business_id': effectiveBizId,
              if (locId != null && locId > 0) 'location_id': locId,
              'name': name,
              'subtitle': subtitle,
              'category_id': categoryId,
              'sku': sku,
              'brand': brand,
              'price': price,
              'track_stock': trackStock,
              'label_printer_enabled': labelPrinterEnabled ? 1 : 0,
              if (trackStock && stock != null) 'stock': stock,
              'status': status,
              'image_url': imageUrl,
              'product_type': productType,
              if (tid != null && tid > 0) 'terminal_id': tid,
              'modifiers': ?modifiers,
              'combo_item_ids': ?comboItemIds,
              if (hasScheduleField) ...{
                'serving_start_date': servingStartDate,
                'serving_end_date': servingEndDate,
                'serving_start_time': servingStartTime,
                'serving_end_time': servingEndTime,
                'serving_days': servingDays,
                'serving_sequence': servingSequence,
              },
              if (hasProductTaxField) ...{
                'product_tax_enabled': productTaxEnabled ?? false,
                'product_tax_type': productTaxType,
                'product_tax_id': productTaxId,
                'product_tax_group_id': productTaxGroupId,
                'product_tax_name': productTaxName,
                'product_tax_percentage': productTaxPercentage,
              },
              if (hasVariations != null) ...{
                'has_variations': hasVariations,
                'variation_attributes': variationAttributes ?? const [],
                'variations': variations ?? const [],
              },
            }),
          )
          .timeout(const Duration(seconds: 15));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  // ── Update Product ──
  Future<Map<String, dynamic>> updateProduct({
    required int id,
    required String name,
    String? subtitle,
    int? categoryId,
    String? sku,
    String? brand,
    required double price,
    int? stock,
    bool trackStock = false,
    bool? labelPrinterEnabled,
    String status = 'Active',
    String? imageUrl,
    String productType = 'normal',
    String? businessId,
    List<Map<String, dynamic>>? modifiers,
    List<int>? comboItemIds,
    String? servingStartDate,
    String? servingEndDate,
    String? servingStartTime,
    String? servingEndTime,
    String? servingDays,
    int? servingSequence,
    bool includeServingSchedule = false,
    bool? productTaxEnabled,
    String? productTaxType,
    int? productTaxId,
    int? productTaxGroupId,
    String? productTaxName,
    double? productTaxPercentage,
    bool includeProductTax = false,
    bool? hasVariations,
    List<Map<String, dynamic>>? variationAttributes,
    List<Map<String, dynamic>>? variations,
  }) async {
    try {
      final tid = TerminalService.instance.current?.id;
      final effectiveBizId = await _resolveBusinessId(businessId);
      final uri = Uri.parse('${AppConstants.baseUrl}/api/products/$id');
      final hasScheduleField = includeServingSchedule ||
          servingStartDate != null ||
          servingEndDate != null ||
          servingStartTime != null ||
          servingEndTime != null ||
          servingDays != null ||
          servingSequence != null;
      final hasProductTaxField = includeProductTax || productTaxEnabled != null;
      final response = await client
          .put(
            uri,
            headers: await _buildHeaders(json: true, terminalId: tid, businessId: effectiveBizId),
            body: jsonEncode({
              if (effectiveBizId.isNotEmpty) 'business_id': effectiveBizId,
              'name': name,
              'subtitle': subtitle,
              'category_id': categoryId,
              'sku': sku,
              'brand': brand,
              'price': price,
              'track_stock': trackStock,
              if (labelPrinterEnabled != null)
                'label_printer_enabled': labelPrinterEnabled ? 1 : 0,
              if (trackStock && stock != null) 'stock': stock,
              'status': status,
              'image_url': imageUrl,
              'product_type': productType,
              if (tid != null && tid > 0) 'terminal_id': tid,
              'modifiers': ?modifiers,
              'combo_item_ids': ?comboItemIds,
              if (hasScheduleField) ...{
                'serving_start_date': servingStartDate,
                'serving_end_date': servingEndDate,
                'serving_start_time': servingStartTime,
                'serving_end_time': servingEndTime,
                'serving_days': servingDays,
                'serving_sequence': servingSequence,
              },
              if (hasProductTaxField) ...{
                'product_tax_enabled': productTaxEnabled ?? false,
                'product_tax_type': productTaxType,
                'product_tax_id': productTaxId,
                'product_tax_group_id': productTaxGroupId,
                'product_tax_name': productTaxName,
                'product_tax_percentage': productTaxPercentage,
              },
              if (hasVariations != null) ...{
                'has_variations': hasVariations,
                'variation_attributes': variationAttributes ?? const [],
                'variations': variations ?? const [],
              },
            }),
          )
          .timeout(const Duration(seconds: 15));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  // ── Delete Product ──
  /// Flips a product between In Stock and Out of Stock.
  ///
  /// A dedicated endpoint rather than a full update: the Inventory list toggles
  /// this inline, and resending the whole product to change one flag would let
  /// a stale row overwrite someone else's concurrent edit.
  Future<Map<String, dynamic>> updateStockStatus({
    required int id,
    required bool outOfStock,
    String? businessId,
  }) async {
    try {
      final tid = TerminalService.instance.current?.id;
      final effectiveBizId = await _resolveBusinessId(businessId);
      final uri =
          Uri.parse('${AppConstants.baseUrl}/api/products/$id/stock-status');
      final response = await client
          .patch(
            uri,
            headers: await _buildHeaders(json: true, terminalId: tid, businessId: effectiveBizId),
            body: jsonEncode({
              'stock_status': outOfStock ? 'OutOfStock' : 'InStock',
              if (tid != null && tid > 0) 'terminal_id': tid,
              if (effectiveBizId.isNotEmpty) 'business_id': effectiveBizId,
            }),
          )
          .timeout(const Duration(seconds: 15));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Adjust stock count directly (Restock, manual count change, adjustment, or toggle tracking).
  Future<Map<String, dynamic>> adjustStock({
    required int id,
    int? adjustment,
    int? newStock,
    bool? trackStock,
    String? notes,
    String? businessId,
  }) async {
    try {
      final tid = TerminalService.instance.current?.id;
      final effectiveBizId = await _resolveBusinessId(businessId);
      final uri =
          Uri.parse('${AppConstants.baseUrl}/api/products/$id/adjust-stock');
      final response = await client
          .patch(
            uri,
            headers: await _buildHeaders(json: true, terminalId: tid, businessId: effectiveBizId),
            body: jsonEncode({
              'adjustment': ?adjustment,
              'new_stock': ?newStock,
              'track_stock': ?trackStock,
              'notes': ?notes,
              if (tid != null && tid > 0) 'terminal_id': tid,
              if (effectiveBizId.isNotEmpty) 'business_id': effectiveBizId,
            }),
          )
          .timeout(const Duration(seconds: 15));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  Future<Map<String, dynamic>> deleteProduct(int id, {String? businessId}) async {
    try {
      final tid = TerminalService.instance.current?.id;
      final effectiveBizId = await _resolveBusinessId(businessId);
      final params = <String>[];
      if (tid != null && tid > 0) params.add('terminal_id=$tid');
      if (effectiveBizId.isNotEmpty) params.add('business_id=${Uri.encodeComponent(effectiveBizId)}');
      final query = params.isNotEmpty ? '?${params.join('&')}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/products/$id$query');
      final response = await client
          .delete(uri, headers: await _buildHeaders(terminalId: tid, businessId: effectiveBizId))
          .timeout(const Duration(seconds: 15));
      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  // ── Shared Mutate Helpers for Centralized Modifiers & Modifier Sets ──
  Future<Map<String, dynamic>> _sendMutation({
    required String method,
    required String path,
    Map<String, dynamic>? payload,
    String? businessId,
  }) async {
    try {
      final tid = TerminalService.instance.current?.id;
      final effectiveBizId = await _resolveBusinessId(businessId);

      if (method == 'DELETE') {
        final params = <String>[];
        if (tid != null && tid > 0) params.add('terminal_id=$tid');
        if (effectiveBizId.isNotEmpty) {
          params.add('business_id=${Uri.encodeComponent(effectiveBizId)}');
        }
        final query = params.isNotEmpty ? '?${params.join('&')}' : '';
        final uri = Uri.parse('${AppConstants.baseUrl}$path$query');
        final response = await client
            .delete(
              uri,
              headers: await _buildHeaders(
                terminalId: tid,
                businessId: effectiveBizId,
              ),
            )
            .timeout(const Duration(seconds: 15));
        return ApiErrorHelper.fromHttpResponse(response);
      }

      final uri = Uri.parse('${AppConstants.baseUrl}$path');
      final headers = await _buildHeaders(
        json: true,
        terminalId: tid,
        businessId: effectiveBizId,
      );
      final locId = await AuthService.instance.getLocationId();
      final encoded = jsonEncode({
        ...?payload,
        if (effectiveBizId.isNotEmpty) 'business_id': effectiveBizId,
        if (method == 'POST' && locId != null && locId > 0) 'location_id': locId,
        if (tid != null && tid > 0) 'origin_terminal_id': tid,
      });

      final response = await (method == 'POST'
              ? client.post(uri, headers: headers, body: encoded)
              : client.put(uri, headers: headers, body: encoded))
          .timeout(const Duration(seconds: 15));
      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  Future<Map<String, dynamic>> createModifier({
    required String name,
    required double price,
    String status = 'Active',
    String? businessId,
  }) => _sendMutation(
    method: 'POST',
    path: '/api/modifiers',
    payload: {'name': name, 'price': price, 'status': status},
    businessId: businessId,
  );

  Future<Map<String, dynamic>> updateModifier({
    required int id,
    required String name,
    required double price,
    String status = 'Active',
    String? businessId,
  }) => _sendMutation(
    method: 'PUT',
    path: '/api/modifiers/$id',
    payload: {'name': name, 'price': price, 'status': status},
    businessId: businessId,
  );

  Future<Map<String, dynamic>> deleteModifier(int id, {String? businessId}) =>
      _sendMutation(
        method: 'DELETE',
        path: '/api/modifiers/$id',
        businessId: businessId,
      );

  Future<Map<String, dynamic>> createModifierSet({
    required String name,
    required List<int> productIds,
    required List<int> modifierIds,
    required int minSelection,
    required int maxSelection,
    String status = 'Active',
    String? businessId,
  }) => _sendMutation(
    method: 'POST',
    path: '/api/modifier-sets',
    payload: {
      'name': name,
      'product_ids': productIds,
      'modifier_ids': modifierIds,
      'min_selection': minSelection,
      'max_selection': maxSelection,
      'status': status,
    },
    businessId: businessId,
  );

  Future<Map<String, dynamic>> updateModifierSet({
    required int id,
    required String name,
    required List<int> productIds,
    required List<int> modifierIds,
    required int minSelection,
    required int maxSelection,
    String status = 'Active',
    String? businessId,
  }) => _sendMutation(
    method: 'PUT',
    path: '/api/modifier-sets/$id',
    payload: {
      'name': name,
      'product_ids': productIds,
      'modifier_ids': modifierIds,
      'min_selection': minSelection,
      'max_selection': maxSelection,
      'status': status,
    },
    businessId: businessId,
  );

  Future<Map<String, dynamic>> deleteModifierSet(
    int id, {
    String? businessId,
  }) => _sendMutation(
    method: 'DELETE',
    path: '/api/modifier-sets/$id',
    businessId: businessId,
  );
}
