import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';
import '../models/location_model.dart';
import '../models/terminal_model.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'location_service.dart';

/// Fetches the business's terminals and remembers which one this device is.
///
/// The selection is stored on the device rather than the server: the same user
/// can be signed in on the front counter and on a tablet at the same time, and
/// each of those is a different terminal.
class TerminalService {
  TerminalService._();
  static final TerminalService instance = TerminalService._();

  /// Overridable HTTP client so widget and unit tests can drive terminal
  /// selection without a live server.
  @visibleForTesting
  http.Client client = http.Client();

  /// Active HTTP client shared internally across session-aware services.
  http.Client get activeClient => client;

  static const String _prefTerminalPrintReceiptMap =
      'pref_terminal_print_receipt_map';

  /// In-memory mirror of the stored terminal, so the many callers that gate on
  /// [current] do not each have to await SharedPreferences on every rebuild.
  TerminalModel? _current;
  TerminalModel? get current => _current;

  bool get hasTerminal => _current != null;

  /// True when the selected terminal may print. Defaults to false when no
  /// terminal has been chosen — printing is opt-in, never assumed.
  bool get canPrint => _current?.canPrint ?? false;

  /// In-memory cache of locally saved print-receipt toggle states per terminal ID.
  Map<int, bool>? _localPrintReceiptMap;

  /// One-shot notice shown on [TerminalSelectionScreen] when startup context
  /// revalidation cleared a deactivated/reassigned location or terminal.
  String? _pendingStartupNotice;
  void setStartupNotice(String? message) {
    final clean = message?.trim();
    _pendingStartupNotice = (clean != null && clean.isNotEmpty) ? clean : null;
  }

  String? consumeStartupNotice() {
    final msg = _pendingStartupNotice;
    _pendingStartupNotice = null;
    return msg;
  }

  /// Loads terminals for the signed-in user's business (optionally scoped to [locationId]).
  ///
  /// [subOnly] restricts the result to Sub terminals, which is what the Mobile
  /// POS needs — a phone must never claim to be the Primary till.
  ///
  /// [includeInactive] fetches all terminals regardless of status. Used by the
  /// Terminals settings screen so the operator sees the full picture.
  Future<Map<String, dynamic>> fetchTerminals({
    bool subOnly = false,
    bool includeInactive = false,
    int? locationId,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      final cur = _current;
      final localTerminals = <TerminalModel>[
        if (cur != null && (!subOnly || cur.isSub)) cur,
      ];
      return {
        'success': true,
        'offline': true,
        'terminals': localTerminals,
      };
    }
    try {
      final token = await AuthService.instance.getToken();
      if (token == null || token.isEmpty) {
        return {
          'success': false,
          'message': 'Your session has expired. Please sign in again.',
          'terminals': <TerminalModel>[],
        };
      }

      final effectiveLocId = (locationId != null && locationId > 0)
          ? locationId
          : LocationService.instance.currentLocationId;

      final params = <String>[
        if (!includeInactive) 'status=Active',
        if (subOnly) 'type=Sub',
      ];
      final bizId = await AuthService.instance.getBusinessId();
      if (bizId != null && bizId.isNotEmpty) {
        params.add('business_id=${Uri.encodeQueryComponent(bizId)}');
      }
      if (effectiveLocId != null && effectiveLocId > 0) {
        params.add('location_id=$effectiveLocId');
      }
      final queryStr = params.isEmpty ? '' : '?${params.join('&')}';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/terminals$queryStr');

      final headers = await AuthService.instance.getAuthHeaders(
        locationIdOverride: effectiveLocId,
        includeLocationHeader: effectiveLocId != null && effectiveLocId > 0,
      );
      final response = await client.get(
        uri,
        headers: headers,
      ).timeout(const Duration(seconds: 15));

      final body = ApiErrorHelper.fromHttpResponse(response);

      if (body['success'] == true) {
        final raw = body['terminals'] as List<dynamic>? ?? [];
        final localMap = await getLocalPrintReceiptMap();
        final terminals = raw.map((e) {
          final t = TerminalModel.fromJson(e as Map<String, dynamic>);
          if (localMap.containsKey(t.id)) {
            return t.copyWith(printReceipt: localMap[t.id]);
          }
          return t;
        }).where((t) {
          if (effectiveLocId == null || effectiveLocId <= 0) return true;
          return t.locationId == null || t.locationId == effectiveLocId;
        }).toList();

        return {
          'success': true,
          'terminals': terminals,
        };
      }

        return {
          ...body,
          'terminals': <TerminalModel>[],
          'unauthorized': response.statusCode == 401 || response.statusCode == 403,
        };
      } catch (e) {
      // If server is unreachable, return locally cached terminal only when it matches requested location
      final localTerminals = <TerminalModel>[];
      final cur = _current;
      if (cur != null &&
          (locationId == null ||
              locationId <= 0 ||
              cur.locationId == null ||
              cur.locationId == locationId)) {
        localTerminals.add(cur);
      }
      return ApiErrorHelper.fromException(
        e,
        extra: {'terminals': localTerminals},
      );
    }
  }

  // ── Local Print Receipt Settings ─────────────────────────

  /// Loads the map of `{ terminalId: printReceipt }` from SharedPreferences.
  Future<Map<int, bool>> getLocalPrintReceiptMap() async {
    if (_localPrintReceiptMap != null) return _localPrintReceiptMap!;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefTerminalPrintReceiptMap);
    final map = <int, bool>{};
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        for (final entry in decoded.entries) {
          final id = int.tryParse(entry.key);
          if (id != null && entry.value is bool) {
            map[id] = entry.value as bool;
          }
        }
      } catch (_) {}
    }
    _localPrintReceiptMap = map;
    return map;
  }

  /// Sets and persists the `print_receipt` toggle for a terminal locally.
  Future<void> setLocalTerminalPrintReceipt(int terminalId, bool printReceipt) async {
    final map = await getLocalPrintReceiptMap();
    map[terminalId] = printReceipt;
    _localPrintReceiptMap = map;

    final prefs = await SharedPreferences.getInstance();
    final jsonMap = map.map((k, v) => MapEntry(k.toString(), v));
    await prefs.setString(_prefTerminalPrintReceiptMap, jsonEncode(jsonMap));

    if (_current != null && _current!.id == terminalId) {
      _current = _current!.copyWith(printReceipt: printReceipt);
      await prefs.setString(AppConstants.prefTerminal, _current!.toJsonString());
    }
  }

  /// Checks whether receipt printing is enabled for a given terminal ID.
  /// The Primary POS is always considered enabled for printing.
  /// For Sub-terminals, reads local SharedPreferences state first.
  bool isReceiptPrintEnabledForTerminal(int? terminalId) {
    if (terminalId == null) return true;
    if (_current != null && _current!.id == terminalId && _current!.isPrimary) {
      return true;
    }
    if (_localPrintReceiptMap != null && _localPrintReceiptMap!.containsKey(terminalId)) {
      return _localPrintReceiptMap![terminalId]!;
    }
    if (_current != null && _current!.id == terminalId) {
      return _current!.isPrimary ? true : _current!.printReceipt;
    }
    return true;
  }

  /// Checks whether receipt printing is enabled for the currently active terminal on this device.
  /// The Primary POS is always enabled.
  bool isCurrentTerminalReceiptPrintEnabled() {
    final cur = _current;
    if (cur == null) return false;
    if (cur.isPrimary) return true;
    return isReceiptPrintEnabledForTerminal(cur.id);
  }

  // ── Persistence ───────────────────────────────────

  /// Commits the active terminal (and atomically persists its [location] context).
  Future<void> selectTerminal(
    TerminalModel terminal, {
    LocationModel? location,
  }) async {
    final localMap = await getLocalPrintReceiptMap();
    final effectivePrintReceipt =
        localMap[terminal.id] ?? terminal.printReceipt;
    final resolvedLoc = location ??
        ((terminal.locationId != null && terminal.locationId! > 0)
            ? LocationModel(
                id: terminal.locationId!,
                businessId: terminal.businessId,
                name: terminal.locationName ?? 'Location #${terminal.locationId}',
                locationCode: terminal.locationCode ?? '',
              )
            : null);

    _current = terminal.copyWith(
      locationId: resolvedLoc?.id ?? terminal.locationId,
      locationName: resolvedLoc?.name ?? terminal.locationName,
      locationCode: resolvedLoc?.locationCode ?? terminal.locationCode,
      printReceipt: effectivePrintReceipt,
    );

    if (resolvedLoc != null && resolvedLoc.id > 0) {
      await LocationService.instance.saveLocation(resolvedLoc);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.prefTerminal, _current!.toJsonString());
  }

  /// Restores the stored terminal into [current] alongside its location context.
  /// Call once at startup, before anything reads [canPrint] or syncs branch data.
  Future<TerminalModel?> loadStoredTerminal() async {
    await LocationService.instance.loadStoredLocation();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(AppConstants.prefTerminal);
    if (raw == null || raw.isEmpty) {
      _current = null;
      return null;
    }

    try {
      final parsed = TerminalModel.fromJsonString(raw);
      final localMap = await getLocalPrintReceiptMap();
      final effectivePrintReceipt =
          localMap[parsed.id] ?? parsed.printReceipt;
      _current = parsed.copyWith(printReceipt: effectivePrintReceipt);

      // Keep LocationService consistent with the restored terminal if location prefs were absent
      if (!LocationService.instance.hasLocation &&
          parsed.locationId != null &&
          parsed.locationId! > 0) {
        await LocationService.instance.saveLocation(
          LocationModel(
            id: parsed.locationId!,
            businessId: parsed.businessId,
            name: parsed.locationName ?? 'Location #${parsed.locationId}',
            locationCode: parsed.locationCode ?? '',
          ),
        );
      }
    } catch (_) {
      // A stored value written by an older build is not worth crashing over;
      // dropping it just sends the user back to terminal selection.
      _current = null;
      await prefs.remove(AppConstants.prefTerminal);
    }
    return _current;
  }

  Future<void> clearTerminal() async {
    _current = null;
    _localPrintReceiptMap = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(AppConstants.prefTerminal);
    await prefs.remove(_prefTerminalPrintReceiptMap);
    await LocationService.instance.clearLocation();
  }

  /// Toggles the `print_receipt` flag for a terminal locally and best-effort on the server.
  ///
  /// Always saves locally first so no server/admin dependency blocks the cashier.
  Future<Map<String, dynamic>> updateTerminalPrintReceipt({
    required int terminalId,
    required bool printReceipt,
  }) async {
    // 1. Save locally in SharedPreferences immediately
    await setLocalTerminalPrintReceipt(terminalId, printReceipt);

    // 2. Best-effort async update to backend
    try {
      final token = await AuthService.instance.getToken();
      if (token != null && token.isNotEmpty) {
        final bizId = await AuthService.instance.getBusinessId();
        final uri = Uri.parse(
            '${AppConstants.baseUrl}/api/terminals/$terminalId/print-receipt');

        final headers = await AuthService.instance.getAuthHeaders(isJson: true);
        final response = await client
            .patch(
              uri,
              headers: headers,
              body: jsonEncode({
                'print_receipt': printReceipt,
                if (bizId != null && bizId.isNotEmpty) 'business_id': bizId,
              }),
            )
            .timeout(const Duration(seconds: 10));

        if (response.statusCode == 200) {
          final body = jsonDecode(response.body) as Map<String, dynamic>;
          return {
            'success': true,
            'message': body['message']?.toString() ??
                'Receipt printing ${printReceipt ? 'enabled' : 'disabled'}.',
            'terminal': body['terminal'],
          };
        }
      }
    } catch (_) {
      // Non-fatal: Local save succeeded
    }

    return {
      'success': true,
      'message': 'Receipt printing ${printReceipt ? 'enabled' : 'disabled'}.',
    };
  }
}

