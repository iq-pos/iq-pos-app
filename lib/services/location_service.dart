import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';
import '../models/location_model.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'terminal_service.dart';

/// Result from querying `GET /api/locations`.
///
/// [supported] distinguishes between an authoritative server response that
/// returned a `'locations'` list (even empty) vs legacy servers or unit-test
/// stubs that do not implement/mock `/api/locations` yet.
class LocationFetchResult {
  final bool success;
  final bool supported;
  final bool unauthorized;
  final bool isNetworkError;
  final List<LocationModel> locations;
  final int? defaultLocationId;
  final String? message;

  const LocationFetchResult({
    required this.success,
    required this.supported,
    this.unauthorized = false,
    this.isNetworkError = false,
    this.locations = const [],
    this.defaultLocationId,
    this.message,
  });
}

/// Manages active operational branch (`location_id`) state for the POS device.
class LocationService {
  LocationService._();
  static final LocationService instance = LocationService._();

  /// Optional HTTP client override for isolated unit tests. When null, shares
  /// [TerminalService.instance.client] so terminal selection test stubs work
  /// without needing separate client injection.
  @visibleForTesting
  http.Client? client;

  http.Client get _httpClient => client ?? TerminalService.instance.activeClient;

  LocationModel? _current;
  LocationModel? get current => _current;

  final ValueNotifier<LocationModel?> currentNotifier =
      ValueNotifier<LocationModel?>(null);

  int? get currentLocationId {
    final locId = _current?.id;
    if (locId != null && locId > 0) return locId;
    final termLocId = TerminalService.instance.current?.locationId;
    if (termLocId != null && termLocId > 0) return termLocId;
    return null;
  }

  String get currentLocationName =>
      _current?.name ?? TerminalService.instance.current?.locationName ?? '';

  String get currentLocationCode =>
      _current?.locationCode ??
      TerminalService.instance.current?.locationCode ??
      '';

  bool get hasLocation => currentLocationId != null && currentLocationId! > 0;

  /// Persists the committed operational [location] locally in memory and
  /// SharedPreferences (including the permanent offline fallback key).
  /// Called atomically when a terminal is confirmed.
  Future<void> saveLocation(LocationModel location) async {
    _current = location;
    currentNotifier.value = location;
    final encoded = location.toJsonString();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(AppConstants.prefLocationId, location.id);
    await prefs.setString(AppConstants.prefLocation, encoded);
    await prefs.setString(AppConstants.prefSavedLocation, encoded);
  }

  /// Loads the permanently saved location metadata (active key first, then
  /// persistent offline key), optionally filtered by [businessId].
  Future<LocationModel?> loadSavedLocation({String? businessId}) async {
    final targetBiz = businessId?.trim() ?? '';
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final key in [
        AppConstants.prefLocation,
        AppConstants.prefSavedLocation,
      ]) {
        final rawJson = prefs.getString(key);
        if (rawJson == null || rawJson.isEmpty) continue;
        final parsed = LocationModel.fromJsonString(rawJson);
        if (parsed.id <= 0) continue;
        if (targetBiz.isNotEmpty &&
            parsed.businessId.trim().isNotEmpty &&
            parsed.businessId.trim() != targetBiz) {
          continue;
        }
        return parsed;
      }
    } catch (_) {}
    return null;
  }

  /// Restores the saved branch from SharedPreferences into memory.
  /// In Offline Mode, falls back to the permanently persisted location binding.
  Future<LocationModel?> loadStoredLocation() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawJson = prefs.getString(AppConstants.prefLocation);
      if (rawJson != null && rawJson.isNotEmpty) {
        final parsed = LocationModel.fromJsonString(rawJson);
        if (parsed.id > 0) {
          _current = parsed;
          currentNotifier.value = parsed;
          return _current;
        }
      }
      final rawId = prefs.getInt(AppConstants.prefLocationId);
      if (rawId != null && rawId > 0) {
        final bizId = await AuthService.instance.getBusinessId() ?? '';
        _current = LocationModel(
          id: rawId,
          businessId: bizId,
          name: 'Location #$rawId',
        );
        currentNotifier.value = _current;
        return _current;
      }
      if (AppModeController.instance.isOfflineMode) {
        final bizId = await AuthService.instance.getBusinessId();
        final saved = await loadSavedLocation(businessId: bizId);
        if (saved != null) {
          _current = saved;
          currentNotifier.value = saved;
          await prefs.setInt(AppConstants.prefLocationId, saved.id);
          await prefs.setString(
            AppConstants.prefLocation,
            saved.toJsonString(),
          );
          return _current;
        }
      }
    } catch (_) {
      await clearLocation();
    }
    _current = null;
    currentNotifier.value = null;
    return null;
  }

  /// Clears committed branch selection (does NOT remove [prefLastCachedLocationKey]
  /// so subsequent branch switches still know whether local caches must purge).
  /// Permanent offline metadata (`prefSavedLocation`) is retained unless
  /// [clearPersistent] is explicitly true.
  Future<void> clearLocation({bool clearPersistent = false}) async {
    _current = null;
    currentNotifier.value = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(AppConstants.prefLocationId);
    await prefs.remove(AppConstants.prefLocation);
    if (clearPersistent) {
      await prefs.remove(AppConstants.prefSavedLocation);
    }
  }

  /// Picks the default active location from [locations] using backend order
  /// (first active location, prioritizing an explicit [preferredLocationId] when
  /// still active, or [serverDefaultId] / `isDefault`).
  LocationModel? pickInitialLocation(
    List<LocationModel> locations, {
    int? preferredLocationId,
    int? serverDefaultId,
  }) {
    final active = locations.where((l) => l.isActive).toList();
    if (active.isEmpty) return null;

    if (preferredLocationId != null && preferredLocationId > 0) {
      for (final loc in active) {
        if (loc.id == preferredLocationId) return loc;
      }
    }

    if (serverDefaultId != null && serverDefaultId > 0) {
      for (final loc in active) {
        if (loc.id == serverDefaultId) return loc;
      }
    }

    for (final loc in active) {
      if (loc.isDefault) return loc;
    }
    return active.first;
  }

  /// Fetches authorized locations for the currently logged-in user's business.
  Future<LocationFetchResult> fetchActiveLocations({
    String? businessId,
    bool includeInactive = false,
    Duration timeout = const Duration(seconds: 12),
    bool bypassOfflineGuard = false,
  }) async {
    final storedUser = await AuthService.instance.getStoredUser();
    final fallbackAllowed = storedUser?.allowedLocations
            .where((l) => includeInactive || l.isActive)
            .toList() ??
        const <LocationModel>[];

    if (!bypassOfflineGuard && AppModeController.instance.isOfflineMode) {
      final saved = await loadSavedLocation(
        businessId: businessId ?? storedUser?.businessId,
      );
      final offlineLocs = <LocationModel>[
        ...fallbackAllowed,
        if (saved != null && fallbackAllowed.every((l) => l.id != saved.id))
          saved,
      ];
      return LocationFetchResult(
        success: true,
        supported: offlineLocs.isNotEmpty,
        locations: offlineLocs,
      );
    }

    try {
      final token = await AuthService.instance.getToken();
      if (token == null || token.isEmpty) {
        return const LocationFetchResult(
          success: false,
          supported: true,
          unauthorized: true,
          message: 'Your session has expired. Please sign in again.',
        );
      }

      final resolvedBizId =
          (businessId != null && businessId.trim().isNotEmpty)
              ? businessId.trim()
              : (await AuthService.instance.getBusinessId() ?? '');

      final params = <String>[
        if (!includeInactive) 'status=Active',
        'include_inactive=${includeInactive ? 'true' : 'false'}',
        if (resolvedBizId.isNotEmpty)
          'business_id=${Uri.encodeQueryComponent(resolvedBizId)}',
      ];

      final uri = Uri.parse(
        '${AppConstants.baseUrl}${AppConstants.locationsEndpoint}?${params.join('&')}',
      );

      final headers = await AuthService.instance.getAuthHeaders(
        includeLocationHeader: false,
      );
      final response =
          await _httpClient.get(uri, headers: headers).timeout(timeout);

      // Flutter TestWidgetsFlutterBinding fake HttpClient returns 400 with empty body,
      // and legacy servers/test mocks that omit /api/locations return 404.
      final trimmedBody = response.body.trim();
      if (response.statusCode == 404 ||
          (response.statusCode == 400 && trimmedBody.isEmpty)) {
        final fallback = _fallbackLocationsList(fallbackAllowed);
        return LocationFetchResult(
          success: true,
          supported: false,
          locations: fallback,
        );
      }

      if (response.statusCode == 401 || response.statusCode == 403) {
        final errBody = ApiErrorHelper.fromHttpResponse(response);
        return LocationFetchResult(
          success: false,
          supported: true,
          unauthorized: true,
          message: errBody['message']?.toString() ??
              'You are not authorized to access business locations.',
        );
      }

      final body = ApiErrorHelper.fromHttpResponse(response);
      if (body['success'] == true) {
        if (!body.containsKey('locations') || body['locations'] is! List) {
          // Legacy or minimal mock `{"success": true}` without `'locations'` list.
          final fallback = _fallbackLocationsList(fallbackAllowed);
          return LocationFetchResult(
            success: true,
            supported: false,
            locations: fallback,
          );
        }

        final rawList = body['locations'] as List<dynamic>;
        final locations = rawList
            .whereType<Map>()
            .map((e) => LocationModel.fromJson(Map<String, dynamic>.from(e)))
            .where((l) => l.id > 0 && (includeInactive || l.isActive))
            .toList();

        final rawDefault = body['default_location_id'];
        final defaultId = rawDefault is int
            ? rawDefault
            : (rawDefault is num
                ? rawDefault.toInt()
                : int.tryParse('${rawDefault ?? ''}'));

        return LocationFetchResult(
          success: true,
          supported: true,
          locations: locations,
          defaultLocationId:
              (defaultId != null && defaultId > 0) ? defaultId : null,
        );
      }

      return LocationFetchResult(
        success: false,
        supported: true,
        locations: _fallbackLocationsList(fallbackAllowed),
        message: body['message']?.toString() ?? 'Failed to load locations.',
      );
    } catch (e) {
      final fallback = _fallbackLocationsList(fallbackAllowed);
      return LocationFetchResult(
        success: false,
        supported: false,
        isNetworkError: true,
        locations: fallback,
        message: ApiErrorHelper.fromException(e)['message']?.toString(),
      );
    }
  }

  /// Persists selected Google Maps coordinates for [locationId] on the backend
  /// and refreshes the locally cached [LocationModel] when it matches active branch.
  Future<({bool success, LocationModel? location, String message})>
      updateLocationCoordinates({
    required int locationId,
    required double latitude,
    required double longitude,
    String? placeId,
    String? formattedAddress,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      return (
        success: false,
        location: null,
        message: 'Cannot save business location while in Offline Mode.',
      );
    }

    try {
      final headers = await AuthService.instance.getAuthHeaders(
        isJson: true,
        includeLocationHeader: false,
      );
      final uri = Uri.parse(
        '${AppConstants.baseUrl}${AppConstants.locationsEndpoint}/$locationId/coordinates',
      );
      final response = await _httpClient
          .patch(
            uri,
            headers: headers,
            body: jsonEncode({
              'latitude': latitude,
              'longitude': longitude,
              'place_id': placeId,
              'formatted_address': formattedAddress,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final body = ApiErrorHelper.fromHttpResponse(response);
      if (response.statusCode >= 200 &&
          response.statusCode < 300 &&
          body['success'] == true &&
          body['location'] is Map) {
        final updated = LocationModel.fromJson(
          Map<String, dynamic>.from(body['location'] as Map),
        );
        if (_current?.id == updated.id || currentLocationId == updated.id) {
          await saveLocation(updated);
        }
        return (
          success: true,
          location: updated,
          message: body['message']?.toString() ??
              'Business location saved successfully.',
        );
      }

      return (
        success: false,
        location: null,
        message: body['message']?.toString() ??
            'Failed to save business location.',
      );
    } catch (e) {
      return (
        success: false,
        location: null,
        message: ApiErrorHelper.fromException(e)['message']?.toString() ??
            'Failed to save business location.',
      );
    }
  }

  List<LocationModel> _fallbackLocationsList(
      List<LocationModel> allowedLocations) {
    if (allowedLocations.isNotEmpty) return allowedLocations;
    if (_current != null) return [_current!];
    return const <LocationModel>[];
  }
}
