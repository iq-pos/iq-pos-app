import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../constants/app_constants.dart';
import '../data/floor_table_repository.dart';
import '../models/floor_table_model.dart';
import '../state/floor_plan_state.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'settings_service.dart';

class FloorTableService {
  FloorTableService._();
  static final FloorTableService instance = FloorTableService._();

  /// Overridable for tests; defaults to a plain client.
  @visibleForTesting
  http.Client client = http.Client();

  // ── Helpers ────────────────────────────────────────

  Future<String> _resolveBusinessId() async {
    try {
      final user = await AuthService.instance.getStoredUser();
      return user?.businessId.trim() ?? '';
    } catch (_) {
      return '';
    }
  }

  Future<String> _contextQuery(
    String businessId, {
    Map<String, String>? extra,
  }) async {
    final locId = await AuthService.instance.getLocationId();
    final params = <String, String>{
      ...?extra,
      if (businessId.isNotEmpty) 'business_id': businessId,
      if (locId != null && locId > 0) 'location_id': '$locId',
    };
    return params.isNotEmpty ? '?${Uri(queryParameters: params).query}' : '';
  }

  // ── FLOOR APIs ────────────────────────────────────

  /// Get list of floors.
  ///
  /// When [forceApi] is false (the default), the in-memory FloorPlanState
  /// is checked first, then SQLite, and the API is only reached if both are
  /// empty. The Repository / FloorPlanState layer handles all of that; this
  /// method is the raw network path used by the repository itself.
  Future<Map<String, dynamic>> getFloors({bool forceApi = false}) async {
    if (!forceApi || AppModeController.instance.isOfflineMode) {
      // 1. Check in-memory state first when active (free).
      final state = FloorPlanState.instance;
      if (state.isReady && state.floors.isNotEmpty) {
        return {'success': true, 'floors': state.floors};
      }
      // 2. Check SharedPreferences synced floors (even if empty).
      if (await SettingsService.instance.hasSyncedFloors()) {
        final syncedFloors = await SettingsService.instance.getLocalFloors();
        return {'success': true, 'floors': syncedFloors};
      }
      // 3. Fall back to legacy SQLite cache (settings_service path).
      final cachedFloors = await SettingsService.instance.getFloorsFromSqlite();
      if (cachedFloors.isNotEmpty || AppModeController.instance.isOfflineMode) {
        return {'success': true, 'floors': cachedFloors};
      }
    }

    try {
      final businessId = await _resolveBusinessId();
      final q = await _contextQuery(businessId);
      final uri = Uri.parse('${AppConstants.baseUrl}/api/floors$q');
      final response = await client
          .get(uri, headers: await AuthService.instance.getAuthHeaders())
          .timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);

      if (body['success'] == true) {
        final rawList = body['floors'] as List<dynamic>? ?? [];
        final floors = rawList
            .map((item) => FloorModel.fromJson(item as Map<String, dynamic>))
            .toList();

        // Keep local SQLite + SharedPreferences caches in sync as well.
        await SettingsService.instance.saveFloorsToSqlite(floors);
        try {
          await SettingsService.instance.saveLocalFloors(floors);
        } catch (_) {}

        return {'success': true, 'floors': floors};
      } else {
        return {
          ...body,
          'floors': <FloorModel>[],
        };
      }
    } catch (e) {
      // Network down — never mask an explicit Online API refresh failure with stale cache.
      if (!forceApi || AppModeController.instance.isOfflineMode) {
        final fallbackFloors = await SettingsService.instance.getLocalFloors();
        if (fallbackFloors.isNotEmpty) {
          return {'success': true, 'floors': fallbackFloors};
        }
      }
      return ApiErrorHelper.fromException(
        e,
        extra: {'floors': <FloorModel>[]},
      );
    }
  }

  /// Add new floor.
  ///
  /// On success, writes through to the new FloorTableRepository cache and
  /// notifies FloorPlanState so the Dine-In screen updates instantly.
  Future<Map<String, dynamic>> addFloor(String name) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Adding floors is unavailable in Offline Mode.',
      };
    }
    try {
      final businessId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final q = await _contextQuery(businessId);
      final uri = Uri.parse('${AppConstants.baseUrl}/api/floors$q');
      final response = await client
          .post(
            uri,
            headers: await AuthService.instance.getAuthHeaders(isJson: true),
            body: jsonEncode({
              'name': name,
              if (businessId.isNotEmpty) 'business_id': businessId,
              if (locId != null && locId > 0) 'location_id': locId,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] == true && body['floor'] != null) {
        final newFloor =
            FloorModel.fromJson(body['floor'] as Map<String, dynamic>);
        // Legacy SQLite (settings service) + SharedPreferences mirror.
        await SettingsService.instance.insertFloorInSqlite(newFloor);
        await SettingsService.instance.upsertLocalFloor(newFloor);
        // New FloorTableCache.
        if (businessId.isNotEmpty) {
          await FloorTableRepository.instance
              .upsertFloorsLocally(businessId, [newFloor]);
          // Mark state stale so next Dine-In open re-reads.
          await FloorPlanState.instance.refresh();
        }
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Update floor name.
  Future<Map<String, dynamic>> updateFloor(int id, String name) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Updating floors is unavailable in Offline Mode.',
      };
    }
    try {
      final businessId = await _resolveBusinessId();
      final q = await _contextQuery(businessId);
      final uri = Uri.parse('${AppConstants.baseUrl}/api/floors/$id$q');
      final response = await client
          .put(
            uri,
            headers: await AuthService.instance.getAuthHeaders(isJson: true),
            body: jsonEncode({'name': name, if (businessId.isNotEmpty) 'business_id': businessId}),
          )
          .timeout(const Duration(seconds: 15));

      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] == true) {
        await SettingsService.instance.updateFloorInSqlite(id, name);
        await SettingsService.instance.updateLocalFloorName(id, name);
        // Refresh cache — cheapest correct approach since we don't have the
        // full updated floor object returned here.
        if (businessId.isNotEmpty) {
          await FloorTableRepository.instance
              .upsertFloorsLocally(businessId,
                  [FloorModel(id: id, name: name)]);
          await FloorPlanState.instance.refresh();
        }
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Delete floor.
  Future<Map<String, dynamic>> deleteFloor(int id) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Deleting floors is unavailable in Offline Mode.',
      };
    }
    try {
      final businessId = await _resolveBusinessId();
      final q = await _contextQuery(businessId);
      final uri = Uri.parse('${AppConstants.baseUrl}/api/floors/$id$q');
      final response = await client
          .delete(uri, headers: await AuthService.instance.getAuthHeaders())
          .timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] == true) {
        await SettingsService.instance.deleteFloorFromSqlite(id);
        await SettingsService.instance.removeLocalFloor(id);
        if (businessId.isNotEmpty) {
          await FloorTableRepository.instance
              .removeFloorLocally(businessId, id);
          await FloorPlanState.instance.refresh();
        }
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  // ── TABLE APIs ────────────────────────────────────

  /// Get list of tables (filter by [floorId] optional).
  ///
  /// When [forceApi] is false, reads from [FloorPlanState] or synced
  /// SharedPreferences first before calling `/api/tables`.
  Future<Map<String, dynamic>> getTables({
    int? floorId,
    bool forceApi = false,
  }) async {
    if (!forceApi || AppModeController.instance.isOfflineMode) {
      final state = FloorPlanState.instance;
      if (state.isReady) {
        final localTables = floorId != null
            ? state.tablesForFloor(floorId)
            : state.tables;
        return {'success': true, 'tables': localTables};
      }
      if (await SettingsService.instance.hasSyncedTables()) {
        final syncedTables =
            await SettingsService.instance.getLocalTables(floorId: floorId);
        return {'success': true, 'tables': syncedTables};
      }
      if (AppModeController.instance.isOfflineMode) {
        return {'success': true, 'tables': <TableModel>[]};
      }
    }

    try {
      final businessId = await _resolveBusinessId();
      final q = await _contextQuery(
        businessId,
        extra: {if (floorId != null) 'floor_id': floorId.toString()},
      );
      final uri = Uri.parse('${AppConstants.baseUrl}/api/tables$q');
      final response = await client
          .get(uri, headers: await AuthService.instance.getAuthHeaders())
          .timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);

      if (body['success'] == true) {
        final rawList = body['tables'] as List<dynamic>? ?? [];
        final tables = rawList
            .map((item) => TableModel.fromJson(item as Map<String, dynamic>))
            .toList();
        if (floorId == null) {
          try {
            await SettingsService.instance.saveLocalTables(tables);
          } catch (_) {}
        }
        return {'success': true, 'tables': tables};
      } else {
        return {
          ...body,
          'tables': <TableModel>[],
        };
      }
    } catch (e) {
      if ((!forceApi || AppModeController.instance.isOfflineMode) &&
          await SettingsService.instance.hasSyncedTables()) {
        final fallback =
            await SettingsService.instance.getLocalTables(floorId: floorId);
        return {'success': true, 'tables': fallback};
      }
      return ApiErrorHelper.fromException(
        e,
        extra: {'tables': <TableModel>[]},
      );
    }
  }

  /// Add new table under floor.
  Future<Map<String, dynamic>> addTable({
    required int floorId,
    required String tableName,
    String status = 'Available',
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Adding tables is unavailable in Offline Mode.',
      };
    }
    try {
      final businessId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final q = await _contextQuery(businessId);
      final uri = Uri.parse('${AppConstants.baseUrl}/api/tables$q');
      final response = await client
          .post(
            uri,
            headers: await AuthService.instance.getAuthHeaders(isJson: true),
            body: jsonEncode({
              'floor_id': floorId,
              'table_name': tableName,
              'status': status,
              if (businessId.isNotEmpty) 'business_id': businessId,
              if (locId != null && locId > 0) 'location_id': locId,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] == true && body['table'] != null) {
        final newTable =
            TableModel.fromJson(body['table'] as Map<String, dynamic>);
        await SettingsService.instance.upsertLocalTable(newTable);
        if (businessId.isNotEmpty) {
          await FloorTableRepository.instance
              .upsertTablesLocally(businessId, [newTable]);
          await FloorPlanState.instance.refresh();
        }
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Update table details.
  Future<Map<String, dynamic>> updateTable({
    required int id,
    int? floorId,
    required String tableName,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Updating tables is unavailable in Offline Mode.',
      };
    }
    try {
      final businessId = await _resolveBusinessId();
      final q = await _contextQuery(businessId);
      final uri = Uri.parse('${AppConstants.baseUrl}/api/tables/$id$q');
      final response = await client
          .put(
            uri,
            headers: await AuthService.instance.getAuthHeaders(isJson: true),
            body: jsonEncode({
              'floor_id': floorId,
              'table_name': tableName,
              if (businessId.isNotEmpty) 'business_id': businessId,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] == true && body['table'] != null) {
        final updated =
            TableModel.fromJson(body['table'] as Map<String, dynamic>);
        await SettingsService.instance.upsertLocalTable(updated);
        if (businessId.isNotEmpty) {
          await FloorTableRepository.instance
              .upsertTablesLocally(businessId, [updated]);
          await FloorPlanState.instance.refresh();
        }
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Update table status ('Available' | 'Reserved').
  ///
  /// After the API confirms the change, updates FloorPlanState immediately
  /// so the Dine-In grid repaints without a table refetch.
  Future<Map<String, dynamic>> updateTableStatus(
      int id, String status) async {
    if (AppModeController.instance.isOfflineMode) {
      await FloorPlanState.instance.onTableStatusChanged(
        tableId: id,
        status: status,
      );
      return {'success': true, 'offline': true};
    }

    try {
      final businessId = await _resolveBusinessId();
      final q = await _contextQuery(businessId);
      final uri =
          Uri.parse('${AppConstants.baseUrl}/api/tables/$id/status$q');
      final response = await client
          .put(
            uri,
            headers: await AuthService.instance.getAuthHeaders(isJson: true),
            body: jsonEncode({
              'status': status,
              if (businessId.isNotEmpty) 'business_id': businessId,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] == true) {
        // Immediate local update — no table refetch needed.
        await FloorPlanState.instance.onTableStatusChanged(
          tableId: id,
          status: status,
        );
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Delete table.
  Future<Map<String, dynamic>> deleteTable(int id) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Deleting tables is unavailable in Offline Mode.',
      };
    }
    try {
      final businessId = await _resolveBusinessId();
      final q = await _contextQuery(businessId);
      final uri = Uri.parse('${AppConstants.baseUrl}/api/tables/$id$q');
      final response = await client
          .delete(uri, headers: await AuthService.instance.getAuthHeaders())
          .timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] == true) {
        await SettingsService.instance.removeLocalTable(id);
        if (businessId.isNotEmpty) {
          await FloorTableRepository.instance
              .removeTableLocally(businessId, id);
          await FloorPlanState.instance.refresh();
        }
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Save visual floor plan layout (table positions, shapes, sizes)
  Future<Map<String, dynamic>> saveFloorPlanLayout({
    required int floorId,
    required double canvasWidth,
    required double canvasHeight,
    required List<Map<String, dynamic>> tables,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Saving floor layout is unavailable in Offline Mode.',
      };
    }
    try {
      final businessId = await _resolveBusinessId();
      final q = await _contextQuery(businessId);
      final uri = Uri.parse('${AppConstants.baseUrl}/api/floors/$floorId/floor-plan$q');
      final response = await client
          .put(
            uri,
            headers: await AuthService.instance.getAuthHeaders(isJson: true),
            body: jsonEncode({
              'canvas_width': canvasWidth.toInt(),
              'canvas_height': canvasHeight.toInt(),
              'tables': tables,
              if (businessId.isNotEmpty) 'business_id': businessId,
            }),
          )
          .timeout(const Duration(seconds: 15));
      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] == true) {
        await FloorPlanState.instance.refresh();
      }
      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Lightweight launch-time API: retrieves all floors and their tables
  /// along with the latest statuses (`GET /api/floors/statuses`).
  /// When [includeActiveOrders] is true, also returns hydrated active Dine-In
  /// orders (`active_orders`) in the same round trip for offline SQLite seeding.
  Future<Map<String, dynamic>> getFloorTableStatuses({
    bool includeActiveOrders = false,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': true,
        'offline': true,
        'floors': FloorPlanState.instance.floors,
        'tables': FloorPlanState.instance.tables,
        'active_orders': const <Map<String, dynamic>>[],
      };
    }
    try {
      final businessId = await _resolveBusinessId();
      final q = await _contextQuery(businessId);
      final sep = q.isEmpty ? '?' : '&';
      final extra = includeActiveOrders ? '${sep}include_active_orders=1' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/floors/statuses$q$extra');
      final response = await client
          .get(uri, headers: await AuthService.instance.getAuthHeaders())
          .timeout(const Duration(seconds: 12));
      final body = ApiErrorHelper.fromHttpResponse(response);

      if (body['success'] != true) {
        return {
          ...body,
          'floors': <FloorModel>[],
          'tables': <TableModel>[],
          'active_orders': const <Map<String, dynamic>>[],
        };
      }

      final rawFloors = body['floors'] as List<dynamic>? ?? const [];
      final floors = <FloorModel>[];
      final tables = <TableModel>[];

      for (final rawF in rawFloors) {
        if (rawF is! Map) continue;
        final floorMap = Map<String, dynamic>.from(rawF);
        final floor = FloorModel.fromJson(floorMap);
        floors.add(floor);

        final rawTables = floorMap['tables'] as List<dynamic>? ?? const [];
        for (final rawT in rawTables) {
          if (rawT is! Map) continue;
          final tableMap = Map<String, dynamic>.from(rawT);
          tableMap['floor_id'] ??= floor.id;
          tableMap['floor_name'] ??= floor.name;
          tables.add(TableModel.fromJson(tableMap));
        }
      }

      final rawActiveOrders = body['active_orders'];
      final activeOrders = rawActiveOrders is List
          ? rawActiveOrders
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList(growable: false)
          : const <Map<String, dynamic>>[];

      return {
        'success': true,
        'floors': floors,
        'tables': tables,
        'active_orders': activeOrders,
      };
    } catch (e) {
      return ApiErrorHelper.fromException(
        e,
        extra: {
          'floors': <FloorModel>[],
          'tables': <TableModel>[],
          'active_orders': const <Map<String, dynamic>>[],
        },
      );
    }
  }
}
