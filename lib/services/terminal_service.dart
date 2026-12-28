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
import 'device_identity_service.dart';
import 'location_service.dart';

enum DeviceCheckOutcome {
  allowed,
  deviceConflict,
  approvalPending,
  approvalRejected,
  inactive,
  locationMismatch,
  notFound,
  unauthorized,
  networkError,
  error,
}

class DeviceCheckResult {
  final DeviceCheckOutcome outcome;
  final String code;
  final String message;
  final String? existingDeviceId;
  final String? existingDeviceName;
  final TerminalModel? terminal;
  final bool pairedNow;
  final int? httpStatus;

  const DeviceCheckResult({
    required this.outcome,
    required this.code,
    required this.message,
    this.existingDeviceId,
    this.existingDeviceName,
    this.terminal,
    this.pairedNow = false,
    this.httpStatus,
  });

  bool get isAllowed => outcome == DeviceCheckOutcome.allowed;
}

class PendingPairingConflict {
  final TerminalModel terminal;
  final LocationModel? location;
  final String existingDeviceName;
  final String? existingDeviceId;

  const PendingPairingConflict({
    required this.terminal,
    this.location,
    required this.existingDeviceName,
    this.existingDeviceId,
  });
}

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

  /// One-shot conflict handoff from app launch (`Situation 1`) to
  /// [TerminalSelectionScreen] so the "Terminal Already Paired" popup appears
  /// immediately once UI is mounted.
  PendingPairingConflict? _pendingPairingConflict;
  void setPendingPairingConflict(PendingPairingConflict? conflict) {
    _pendingPairingConflict = conflict;
  }

  PendingPairingConflict? consumePendingPairingConflict() {
    final c = _pendingPairingConflict;
    _pendingPairingConflict = null;
    return c;
  }

  /// Validates terminal approval & device pairing via `POST /api/terminals/check-device`.
  ///
  /// Must be called ONLY in the 3 designated situations:
  /// 1) App launch, 2) Terminal selection click, 3) Offline -> Online switch.
  Future<DeviceCheckResult> checkDevice({
    required TerminalModel terminal,
    int? locationId,
    DeviceIdentity? identityOverride,
  }) async {
    return _postDevicePairingEndpoint(
      endpoint: '/api/terminals/check-device',
      terminal: terminal,
      locationId: locationId,
      identityOverride: identityOverride,
    );
  }

  /// Replaces the paired physical device on an Approved terminal via
  /// `POST /api/terminals/pair-device` after user confirmation.
  Future<DeviceCheckResult> pairDevice({
    required TerminalModel terminal,
    int? locationId,
    DeviceIdentity? identityOverride,
  }) async {
    return _postDevicePairingEndpoint(
      endpoint: '/api/terminals/pair-device',
      terminal: terminal,
      locationId: locationId,
      identityOverride: identityOverride,
    );
  }

  Future<DeviceCheckResult> _postDevicePairingEndpoint({
    required String endpoint,
    required TerminalModel terminal,
    int? locationId,
    DeviceIdentity? identityOverride,
  }) async {
    try {
      final token = await AuthService.instance.getToken();
      if (token == null || token.isEmpty) {
        return const DeviceCheckResult(
          outcome: DeviceCheckOutcome.unauthorized,
          code: 'UNAUTHORIZED',
          message: 'Your session has expired. Please sign in again.',
        );
      }

      final identity =
          identityOverride ?? await DeviceIdentityService.instance.getDeviceIdentity();
      final bizId = terminal.businessId.trim().isNotEmpty
          ? terminal.businessId.trim()
          : (await AuthService.instance.getBusinessId() ?? '').trim();
      final effectiveLocId = (locationId != null && locationId > 0)
          ? locationId
          : (terminal.locationId ?? LocationService.instance.currentLocationId);

      final uri = Uri.parse('${AppConstants.baseUrl}$endpoint');
      final headers = await AuthService.instance.getAuthHeaders(
        isJson: true,
        locationIdOverride: effectiveLocId,
        includeLocationHeader: effectiveLocId != null && effectiveLocId > 0,
      );

      final response = await client
          .post(
            uri,
            headers: headers,
            body: jsonEncode({
              'terminal_id': terminal.id,
              if (bizId.isNotEmpty) 'business_id': bizId,
              if (effectiveLocId != null && effectiveLocId > 0)
                'location_id': effectiveLocId,
              'device_id': identity.deviceId,
              'device_name': identity.deviceName,
            }),
          )
          .timeout(const Duration(seconds: 12));

      Map<String, dynamic> body = {};
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) body = decoded;
      } catch (_) {}

      final code = body['code']?.toString().trim() ?? '';
      final message = body['message']?.toString().trim() ??
          'Unable to verify terminal pairing.';
      TerminalModel? serverTerminal;
      if (body['terminal'] is Map) {
        try {
          serverTerminal = TerminalModel.fromJson(
            Map<String, dynamic>.from(body['terminal'] as Map),
          );
          await _upsertCachedTerminal(serverTerminal);
        } catch (_) {}
      }

      if (response.statusCode == 200 && body['success'] == true) {
        return DeviceCheckResult(
          outcome: DeviceCheckOutcome.allowed,
          code: code.isNotEmpty ? code : 'APPROVED_MATCH',
          message: message,
          terminal: serverTerminal ?? terminal,
          pairedNow: body['paired_now'] == true,
          httpStatus: response.statusCode,
        );
      }

      if (response.statusCode == 409 || code == 'DEVICE_CONFLICT') {
        return DeviceCheckResult(
          outcome: DeviceCheckOutcome.deviceConflict,
          code: 'DEVICE_CONFLICT',
          message: message,
          existingDeviceId: body['existing_device_id']?.toString(),
          existingDeviceName:
              body['existing_device_name']?.toString().trim().isNotEmpty == true
                  ? body['existing_device_name'].toString().trim()
                  : 'Another Device',
          terminal: serverTerminal ?? terminal,
          httpStatus: response.statusCode,
        );
      }

      if (code == 'APPROVAL_PENDING') {
        return DeviceCheckResult(
          outcome: DeviceCheckOutcome.approvalPending,
          code: code,
          message: message,
          terminal: serverTerminal ?? terminal,
          httpStatus: response.statusCode,
        );
      }

      if (code == 'APPROVAL_REJECTED') {
        return DeviceCheckResult(
          outcome: DeviceCheckOutcome.approvalRejected,
          code: code,
          message: message,
          terminal: serverTerminal ?? terminal,
          httpStatus: response.statusCode,
        );
      }

      if (code == 'TERMINAL_INACTIVE') {
        return DeviceCheckResult(
          outcome: DeviceCheckOutcome.inactive,
          code: code,
          message: message,
          terminal: serverTerminal ?? terminal,
          httpStatus: response.statusCode,
        );
      }

      if (code == 'LOCATION_MISMATCH') {
        return DeviceCheckResult(
          outcome: DeviceCheckOutcome.locationMismatch,
          code: code,
          message: message,
          terminal: serverTerminal ?? terminal,
          httpStatus: response.statusCode,
        );
      }

      if (response.statusCode == 404 || code == 'NOT_FOUND') {
        return DeviceCheckResult(
          outcome: DeviceCheckOutcome.notFound,
          code: 'NOT_FOUND',
          message: message,
          httpStatus: response.statusCode,
        );
      }

      if (response.statusCode == 401 || response.statusCode == 403) {
        return DeviceCheckResult(
          outcome: DeviceCheckOutcome.unauthorized,
          code: code.isNotEmpty ? code : 'UNAUTHORIZED',
          message: message,
          httpStatus: response.statusCode,
        );
      }

      return DeviceCheckResult(
        outcome: DeviceCheckOutcome.error,
        code: code.isNotEmpty ? code : 'ERROR',
        message: message,
        terminal: serverTerminal,
        httpStatus: response.statusCode,
      );
    } catch (e) {
      return DeviceCheckResult(
        outcome: DeviceCheckOutcome.networkError,
        code: 'NETWORK_ERROR',
        message: ApiErrorHelper.fromException(e)['message']?.toString() ??
            'Unable to reach server to validate terminal pairing.',
      );
    }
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
    bool bypassOfflineGuard = false,
  }) async {
    if (!bypassOfflineGuard && AppModeController.instance.isOfflineMode) {
      final bizId = await AuthService.instance.getBusinessId();
      final effectiveLocId = (locationId != null && locationId > 0)
          ? locationId
          : LocationService.instance.currentLocationId;
      final localTerminals = await getCachedTerminals(
        businessId: bizId,
        locationId: effectiveLocId,
        subOnly: subOnly,
      );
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

        if (!includeInactive) {
          final cacheBizId = (bizId != null && bizId.isNotEmpty)
              ? bizId
              : (terminals.isNotEmpty ? terminals.first.businessId : '');
          if (cacheBizId.isNotEmpty) {
            await _cacheTerminalsList(
              terminals,
              businessId: cacheBizId,
              locationId: effectiveLocId,
            );
          }
        }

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
      // If server is unreachable, return all locally cached terminals matching business & location
      final bizId = await AuthService.instance.getBusinessId();
      final effectiveLocId = (locationId != null && locationId > 0)
          ? locationId
          : LocationService.instance.currentLocationId;
      final localTerminals = await getCachedTerminals(
        businessId: bizId,
        locationId: effectiveLocId,
        subOnly: subOnly,
      );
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
      final encoded = _current!.toJsonString();
      await prefs.setString(AppConstants.prefTerminal, encoded);
      await prefs.setString(AppConstants.prefSavedTerminal, encoded);
      await _upsertCachedTerminal(_current!);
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

  Future<void> _cacheTerminalsList(
    List<TerminalModel> fetched, {
    required String businessId,
    int? locationId,
  }) async {
    final targetBiz = businessId.trim();
    if (targetBiz.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = await _readRawCachedTerminals(prefs);
      final kept = existing.where((t) {
        if (t.businessId.trim() != targetBiz) return true;
        if (locationId != null && locationId > 0) {
          return t.locationId != locationId;
        }
        return false;
      }).toList();

      final byId = <String, TerminalModel>{
        for (final t in kept) '${t.businessId.trim()}:${t.id}': t,
        for (final t in fetched)
          '${(t.businessId.trim().isNotEmpty ? t.businessId.trim() : targetBiz)}:${t.id}':
              t.businessId.trim().isNotEmpty
                  ? t
                  : t.copyWith(businessId: targetBiz),
      };
      await prefs.setString(
        AppConstants.prefCachedTerminals,
        jsonEncode(byId.values.map((t) => t.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> _upsertCachedTerminal(TerminalModel terminal) async {
    if (terminal.id <= 0) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = await _readRawCachedTerminals(prefs);
      final targetBiz = terminal.businessId.trim();
      final byId = <String, TerminalModel>{
        for (final t in existing) '${t.businessId.trim()}:${t.id}': t,
        '$targetBiz:${terminal.id}': terminal,
      };
      await prefs.setString(
        AppConstants.prefCachedTerminals,
        jsonEncode(byId.values.map((t) => t.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<List<TerminalModel>> _readRawCachedTerminals(
    SharedPreferences prefs,
  ) async {
    final raw = prefs.getString(AppConstants.prefCachedTerminals);
    if (raw == null || raw.isEmpty) return <TerminalModel>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <TerminalModel>[];
      return decoded
          .whereType<Map>()
          .map((e) => TerminalModel.fromJson(Map<String, dynamic>.from(e)))
          .where((t) => t.id > 0)
          .toList();
    } catch (_) {
      return <TerminalModel>[];
    }
  }

  /// Returns the permanently persisted terminal for this device (falling back
  /// from active `prefTerminal` to `prefSavedTerminal`), scoped to [businessId]
  /// when provided.
  Future<TerminalModel?> getSavedTerminal({String? businessId}) async {
    final targetBiz = businessId?.trim() ?? '';
    final prefs = await SharedPreferences.getInstance();
    final localMap = await getLocalPrintReceiptMap();

    TerminalModel? tryParse(String key) {
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return null;
      try {
        final parsed = TerminalModel.fromJsonString(raw);
        if (parsed.id <= 0) return null;
        if (targetBiz.isNotEmpty &&
            parsed.businessId.trim().isNotEmpty &&
            parsed.businessId.trim() != targetBiz) {
          return null;
        }
        final effectivePrintReceipt =
            localMap[parsed.id] ?? parsed.printReceipt;
        return parsed.copyWith(printReceipt: effectivePrintReceipt);
      } catch (_) {
        return null;
      }
    }

    return tryParse(AppConstants.prefTerminal) ??
        tryParse(AppConstants.prefSavedTerminal);
  }

  /// Returns all locally cached active terminals for [businessId] (optionally
  /// filtered by [locationId] and [subOnly]). Always includes the permanently
  /// saved terminal when it matches the filter.
  Future<List<TerminalModel>> getCachedTerminals({
    String? businessId,
    int? locationId,
    bool subOnly = false,
  }) async {
    final targetBiz = businessId?.trim() ?? '';
    final prefs = await SharedPreferences.getInstance();
    final localMap = await getLocalPrintReceiptMap();
    final rawList = await _readRawCachedTerminals(prefs);
    final saved = await getSavedTerminal(businessId: businessId);

    final byId = <int, TerminalModel>{};
    bool matches(TerminalModel t) {
      if (!t.isActive) return false;
      if (subOnly && !t.isSub) return false;
      if (targetBiz.isNotEmpty &&
          t.businessId.trim().isNotEmpty &&
          t.businessId.trim() != targetBiz) {
        return false;
      }
      if (locationId != null &&
          locationId > 0 &&
          t.locationId != null &&
          t.locationId != locationId) {
        return false;
      }
      return true;
    }

    for (final t in rawList) {
      if (matches(t)) {
        final pr = localMap[t.id] ?? t.printReceipt;
        byId[t.id] = t.copyWith(printReceipt: pr);
      }
    }

    final cur = _current;
    if (cur != null && matches(cur)) {
      final pr = localMap[cur.id] ?? cur.printReceipt;
      byId[cur.id] = cur.copyWith(printReceipt: pr);
    }

    if (saved != null && matches(saved) && !byId.containsKey(saved.id)) {
      byId[saved.id] = saved;
    }

    final out = byId.values.toList();
    out.sort((a, b) {
      if (a.isPrimary != b.isPrimary) return a.isPrimary ? -1 : 1;
      return a.id.compareTo(b.id);
    });
    return out;
  }

  /// Ensures [terminal] (and its [location]) are persisted permanently in local
  /// storage without altering any other session state.
  Future<void> persistTerminalSnapshot(
    TerminalModel terminal, {
    LocationModel? location,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = terminal.toJsonString();
    await prefs.setString(AppConstants.prefSavedTerminal, encoded);
    await _upsertCachedTerminal(terminal);
    if (location != null && location.id > 0) {
      await prefs.setString(
        AppConstants.prefSavedLocation,
        location.toJsonString(),
      );
    }
  }

  /// Commits the active terminal (and atomically persists its [location] context
  /// plus a permanent offline-safe copy so Offline Mode can reuse it).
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
    final encoded = _current!.toJsonString();
    await prefs.setString(AppConstants.prefTerminal, encoded);
    await prefs.setString(AppConstants.prefSavedTerminal, encoded);
    await _upsertCachedTerminal(_current!);
  }

  /// Restores the stored terminal into [current] alongside its location context.
  /// In Offline Mode, automatically falls back to the permanently saved terminal
  /// when the active session key was cleared (e.g. after logout or navigation).
  Future<TerminalModel?> loadStoredTerminal() async {
    await LocationService.instance.loadStoredLocation();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(AppConstants.prefTerminal);
    if (raw == null || raw.isEmpty) {
      if (AppModeController.instance.isOfflineMode) {
        final bizId = await AuthService.instance.getBusinessId();
        final saved = await getSavedTerminal(businessId: bizId);
        if (saved != null) {
          _current = saved;
          await prefs.setString(
            AppConstants.prefTerminal,
            saved.toJsonString(),
          );
          if (!LocationService.instance.hasLocation &&
              saved.locationId != null &&
              saved.locationId! > 0) {
            final savedLoc =
                await LocationService.instance.loadSavedLocation(
              businessId: saved.businessId,
            );
            await LocationService.instance.saveLocation(
              (savedLoc != null && savedLoc.id == saved.locationId)
                  ? savedLoc
                  : LocationModel(
                      id: saved.locationId!,
                      businessId: saved.businessId,
                      name: saved.locationName ??
                          'Location #${saved.locationId}',
                      locationCode: saved.locationCode ?? '',
                    ),
            );
          }
          return _current;
        }
      }
      _current = null;
      return null;
    }

    try {
      final parsed = TerminalModel.fromJsonString(raw);
      final localMap = await getLocalPrintReceiptMap();
      final effectivePrintReceipt =
          localMap[parsed.id] ?? parsed.printReceipt;
      _current = parsed.copyWith(printReceipt: effectivePrintReceipt);

      // Ensure legacy sessions upgrade seamlessly into the permanent offline copy.
      await prefs.setString(
        AppConstants.prefSavedTerminal,
        _current!.toJsonString(),
      );
      await _upsertCachedTerminal(_current!);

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

  /// Clears the locally selected terminal (both active and saved binding) while
  /// preserving business and location information plus the cached terminal list.
  /// Used when the operator chooses "Choose Another Terminal" on the pairing popup.
  Future<void> clearSelectedTerminalPreserveLocation() async {
    _current = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(AppConstants.prefTerminal);
    await prefs.remove(AppConstants.prefSavedTerminal);
  }

  /// Clears the active terminal selection while preserving the permanent
  /// offline terminal cache (`prefSavedTerminal`, `prefCachedTerminals`, and
  /// `prefSavedLocation`) unless [clearPersistent] is explicitly true.
  Future<void> clearTerminal({bool clearPersistent = false}) async {
    _current = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(AppConstants.prefTerminal);
    if (clearPersistent) {
      _localPrintReceiptMap = null;
      await prefs.remove(_prefTerminalPrintReceiptMap);
      await prefs.remove(AppConstants.prefSavedTerminal);
      await prefs.remove(AppConstants.prefCachedTerminals);
    }
    await LocationService.instance.clearLocation(
      clearPersistent: clearPersistent,
    );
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

