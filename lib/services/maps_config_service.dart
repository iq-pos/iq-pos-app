import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../constants/app_constants.dart';
import '../utils/geo_helper.dart';

/// Fetches and caches the optional Google Maps JS API key from `--dart-define`
/// or `/api/maps/config`, and provides key-free address geocoding via `/api/maps/search`.
/// Pure HTTP REST (no sockets).
class MapsConfigService {
  MapsConfigService._();
  static final MapsConfigService instance = MapsConfigService._();

  @visibleForTesting
  http.Client client = http.Client();

  String? _cachedKey;

  Future<String> getGoogleMapsApiKey({bool forceRefresh = false}) async {
    if (AppConstants.googleMapsApiKey.trim().isNotEmpty) {
      return AppConstants.googleMapsApiKey.trim();
    }
    if (!forceRefresh && _cachedKey != null && _cachedKey!.isNotEmpty) {
      return _cachedKey!;
    }

    try {
      final uri = Uri.parse('${AppConstants.baseUrl}${AppConstants.mapsConfigEndpoint}');
      final res = await client
          .get(uri, headers: AppConstants.apiHeaders)
          .timeout(const Duration(seconds: 6));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map && decoded['google_maps_api_key'] != null) {
          final key = decoded['google_maps_api_key'].toString().trim();
          if (key.isNotEmpty) {
            _cachedKey = key;
            return key;
          }
        }
      }
    } catch (_) {
      // Fall back cleanly to key-free Leaflet map
    }

    return _cachedKey ?? '';
  }

  /// Key-free address lookup via backend `/api/maps/search`, falling back to Photon.
  Future<List<Map<String, dynamic>>> searchLocations(String query) async {
    final clean = query.trim();
    if (clean.length < 2) return const [];

    try {
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/maps/search?q=${Uri.encodeQueryComponent(clean)}',
      );
      final res = await client
          .get(uri, headers: AppConstants.apiHeaders)
          .timeout(const Duration(seconds: 8));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map && decoded['results'] is List) {
          final parsed = _normalizeResults(decoded['results'] as List);
          if (parsed.isNotEmpty) return parsed;
        }
      }
    } catch (_) {
      // Fall back directly to Photon geocoder
    }

    try {
      final phUri = Uri.parse(
        'https://photon.komoot.io/api/?limit=5&q=${Uri.encodeQueryComponent(clean)}',
      );
      final res = await client
          .get(phUri, headers: const {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 8));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map && decoded['features'] is List) {
          final out = <Map<String, dynamic>>[];
          for (final raw in decoded['features'] as List) {
            if (raw is! Map) continue;
            final geom = raw['geometry'];
            final coords = geom is Map ? geom['coordinates'] : null;
            if (coords is! List || coords.length < 2) continue;
            final lat = GeoHelper.parseNullableCoord(coords[1]);
            final lng = GeoHelper.parseNullableCoord(coords[0]);
            if (!GeoHelper.isValidLatLng(lat, lng)) continue;
            final props = raw['properties'] is Map ? raw['properties'] as Map : const {};
            final parts = [
              props['name'],
              props['street'],
              props['city'] ?? props['town'] ?? props['village'],
              props['state'],
              props['country'],
            ]
                .map((v) => v?.toString().trim() ?? '')
                .where((v) => v.isNotEmpty)
                .toList();
            if (parts.isEmpty) continue;
            out.add({
              'label': parts.join(', '),
              'latitude': double.parse(lat!.toStringAsFixed(7)),
              'longitude': double.parse(lng!.toStringAsFixed(7)),
            });
          }
          return out;
        }
      }
    } catch (_) {}

    return const [];
  }

  List<Map<String, dynamic>> _normalizeResults(List rawList) {
    final out = <Map<String, dynamic>>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final lat = GeoHelper.parseNullableCoord(item['latitude']);
      final lng = GeoHelper.parseNullableCoord(item['longitude']);
      final label = item['label']?.toString().trim() ?? '';
      if (!GeoHelper.isValidLatLng(lat, lng) || label.isEmpty) continue;
      out.add({
        'label': label,
        'latitude': double.parse(lat!.toStringAsFixed(7)),
        'longitude': double.parse(lng!.toStringAsFixed(7)),
      });
    }
    return out;
  }

  @visibleForTesting
  void clearCache() {
    _cachedKey = null;
  }
}
