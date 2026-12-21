import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';
import '../data/user_sqlite.dart';
import '../models/user_model.dart';
import '../utils/api_error_helper.dart';
import 'business_module_service.dart';
import 'location_service.dart';
import 'terminal_service.dart';

/// Outcome of validating a stored SQLite user's session against the backend API.
class SessionValidationResult {
  final bool isValid;
  final bool credentialsInvalid;
  final bool isLicenseExpired;
  final bool isNetworkError;
  final UserModel? user;
  final String? token;
  final Map<String, dynamic>? rawUserJson;
  final Map<String, dynamic>? responsePayload;
  final String message;

  const SessionValidationResult({
    this.isValid = false,
    this.credentialsInvalid = false,
    this.isLicenseExpired = false,
    this.isNetworkError = false,
    this.user,
    this.token,
    this.rawUserJson,
    this.responsePayload,
    this.message = '',
  });
}

/// Service layer for all authentication-related API calls.
class AuthService {
  AuthService._();
  static final AuthService instance = AuthService._();

  /// HTTP client used for requests; can be swapped in tests.
  @visibleForTesting
  http.Client client = http.Client();

  /// Reactive active user holder so headers, sidebars, and screens stay synced
  /// whenever a user logs in, switches, updates profile, or logs out.
  final ValueNotifier<UserModel?> activeUserNotifier =
      ValueNotifier<UserModel?>(null);

  // ── Register ──────────────────────────────────────
  /// Sends a registration request to the backend.
  /// Returns a [Map] with `success`, `message`, and optionally `user`.
  /// Registration does not create an account — it files one for approval.
  ///
  /// A success here means the details reached the licensing registry and are
  /// waiting for an administrator. The response carries the `customer_id` the
  /// business is known by from now on; it never changes, and it is what the
  /// customer quotes when asking about their approval or renewal.
  Future<Map<String, dynamic>> register({
    required String companyName,
    required String ownerName,
    required String username,
    required String email,
    required String phone,
    required String password,
    required String confirmPassword,
    required String industry,
  }) async {
    try {
      final uri = Uri.parse('${AppConstants.baseUrl}${AppConstants.registerEndpoint}');

      final response = await client
          .post(
            uri,
            headers: AppConstants.jsonHeaders,
            body: jsonEncode({
              'company_name': companyName,
              'owner_name': ownerName,
              'username': username,
              'email': email,
              'phone': phone,
              'password': password,
              'confirm_password': confirmPassword,
              'industry': industry,
            }),
          )
          .timeout(const Duration(seconds: 20));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  // ── Licensing ─────────────────────────────────────
  /// Asks an administrator to extend this business's license.
  ///
  /// [renewalToken] comes from the failed login that reported
  /// `LICENSE_EXPIRED`, and is only issued to the Admin account — staff never
  /// receive one, so they cannot reach this endpoint at all.
  Future<Map<String, dynamic>> renewLicense({
    required String renewalToken,
  }) async {
    try {
      final uri =
          Uri.parse('${AppConstants.baseUrl}${AppConstants.renewLicenseEndpoint}');

      final response = await client
          .post(
            uri,
            headers: AppConstants.jsonHeaders,
            body: jsonEncode({'renewal_token': renewalToken}),
          )
          .timeout(const Duration(seconds: 20));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Current state of a submitted registration, by customer ID.
  Future<Map<String, dynamic>> registrationStatus(String customerId) async {
    try {
      final uri = Uri.parse(
        '${AppConstants.baseUrl}${AppConstants.registrationEndpoint}/$customerId',
      );

      final response = await client
          .get(uri, headers: AppConstants.apiHeaders)
          .timeout(const Duration(seconds: 20));

      return ApiErrorHelper.fromHttpResponse(
        response,
        requireSuccessFlag: false,
      );
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  // ── Login ─────────────────────────────────────────
  /// Sends a login request. On success, persists the token and user to
  /// [SharedPreferences] and returns the full response map.
  Future<Map<String, dynamic>> login({
    required String emailOrUsername,
    required String password,
  }) async {
    try {
      final uri = Uri.parse('${AppConstants.baseUrl}${AppConstants.loginEndpoint}');

      final response = await client
          .post(
            uri,
            headers: AppConstants.jsonHeaders,
            body: jsonEncode({
              'email_or_username': emailOrUsername,
              'password': password,
            }),
          )
          .timeout(const Duration(seconds: 15));

      final body = ApiErrorHelper.fromHttpResponse(response);

      if (body['success'] == true &&
          body['token'] is String &&
          body['user'] is Map<String, dynamic>) {
        final token = body['token'] as String;
        final userMap = body['user'] as Map<String, dynamic>;
        final user = UserModel.fromJson(userMap);
        await activateSession(
          user: user,
          token: token,
          rawUserJson: userMap,
          offlineSecret: password,
        );
      }

      return body;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Persists the active session credentials in [SharedPreferences] and upserts
  /// the authenticated user record in the local SQLite `users` table.
  Future<void> activateSession({
    required UserModel user,
    required String token,
    Map<String, dynamic>? rawUserJson,
    bool? isActive,
    String? offlineSecret,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.prefToken, token);
    await prefs.setString(AppConstants.prefUser, user.toJsonString());
    activeUserNotifier.value = user;
    await UserSqlite.instance.upsertUser(
      user,
      sessionToken: token,
      rawUserJson: rawUserJson,
      isActive: isActive,
      offlineSecret: offlineSecret,
    );
  }

  /// Marks the currently stored user as active (`is_active = 1`) in SQLite
  /// and deactivates all previously active users (`is_active = 0`).
  Future<void> markCurrentUserActive() async {
    final user = await getStoredUser();
    if (user != null && user.id > 0) {
      await UserSqlite.instance.setActiveUser(user.id);
      activeUserNotifier.value = user;
    }
  }

  /// Restores the active user's session credentials from SQLite back into
  /// [SharedPreferences] and updates [activeUserNotifier].
  Future<void> restoreActiveUserSession(StoredUserRecord record) async {
    final token = record.sessionToken.trim();
    if (token.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.prefToken, token);
    await prefs.setString(AppConstants.prefUser, record.user.toJsonString());
    activeUserNotifier.value = record.user;
  }

  /// Updates the cached [UserModel] in [SharedPreferences] and notifies UI
  /// listeners (header, shell permissions) without altering `is_active`.
  Future<void> updateCachedUser(UserModel user) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppConstants.prefUser, user.toJsonString());
    activeUserNotifier.value = user;
  }

  /// Validates a locally stored user's saved session token against the backend
  /// authentication API to confirm the account is still active and its password
  /// has not been changed or revoked in the Admin Panel.
  Future<SessionValidationResult> validateStoredUser(
    StoredUserRecord record,
  ) async {
    const passwordChangedMsg =
        'Your password has been changed in the Admin Panel. Please sign in again.';
    final cleanToken = record.sessionToken.trim();
    if (cleanToken.isEmpty) {
      return const SessionValidationResult(
        credentialsInvalid: true,
        message: passwordChangedMsg,
      );
    }

    try {
      final activeLocId = (await getLocationId()) ?? record.user.locationId;
      final headers = AppConstants.authedHeaders(
        token: cleanToken,
        businessId: record.user.businessId,
        locationId: activeLocId,
        isJson: true,
      );
      final validateUri = Uri.parse(
        '${AppConstants.baseUrl}${AppConstants.validateSessionEndpoint}',
      );
      var response = await client
          .post(
            validateUri,
            headers: headers,
            body: jsonEncode({
              'user_id': record.user.id,
              'business_id': record.user.businessId,
              if (activeLocId != null && activeLocId > 0)
                'location_id': activeLocId,
            }),
          )
          .timeout(const Duration(seconds: 15));

      Map<String, dynamic> body = _tryDecodeMap(response.body);

      // Compatibility fallback if an un-updated server lacks /api/auth/validate-session
      if (response.statusCode == 404 && body['code'] != 'USER_NOT_FOUND') {
        final accountUri = Uri.parse(
          '${AppConstants.baseUrl}${AppConstants.accountEndpoint}',
        );
        response = await client
            .get(accountUri, headers: headers)
            .timeout(const Duration(seconds: 15));
        body = _tryDecodeMap(response.body);
      }

      if (response.statusCode >= 200 &&
          response.statusCode < 300 &&
          body['success'] == true &&
          body['user'] is Map) {
        final rawUser = Map<String, dynamic>.from(body['user'] as Map);
        final refreshedUser = UserModel.fromJson(rawUser);
        if (refreshedUser.status.toLowerCase() == 'inactive') {
          return const SessionValidationResult(
            credentialsInvalid: true,
            message: passwordChangedMsg,
          );
        }
        final returnedToken = body['token']?.toString().trim() ?? '';
        final effectiveToken =
            returnedToken.isNotEmpty ? returnedToken : cleanToken;
        return SessionValidationResult(
          isValid: true,
          user: refreshedUser,
          token: effectiveToken,
          rawUserJson: rawUser,
          responsePayload: body,
        );
      }

      if (body['code'] == 'LICENSE_EXPIRED') {
        return SessionValidationResult(
          isLicenseExpired: true,
          responsePayload: body,
          message: body['message']?.toString() ?? 'License expired.',
        );
      }

      if (response.statusCode == 401 ||
          response.statusCode == 403 ||
          response.statusCode == 404) {
        return const SessionValidationResult(
          credentialsInvalid: true,
          message: passwordChangedMsg,
        );
      }

      return SessionValidationResult(
        isNetworkError: true,
        message: ApiErrorHelper.sanitizeFailureMessage(
          body['message']?.toString(),
          statusCode: response.statusCode,
        ),
      );
    } catch (_) {
      return const SessionValidationResult(
        isNetworkError: true,
        message: ApiErrorHelper.standardErrorMessage,
      );
    }
  }

  static Map<String, dynamic> _tryDecodeMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return <String, dynamic>{};
  }

  /// Queries `/api/auth/validate-session` for a specific [locationId] and returns
  /// the server's `LICENSE_EXPIRED` payload (with a location-scoped `renewal_token`
  /// if Admin) when that location's license is expired, or `null` otherwise.
  Future<Map<String, dynamic>?> validateLocationLicense(int locationId) async {
    try {
      final token = await getToken();
      final user = await getStoredUser();
      if (token == null || token.isEmpty || user == null) return null;

      final headers = AppConstants.authedHeaders(
        token: token,
        businessId: user.businessId,
        locationId: locationId,
        isJson: true,
      );
      final uri = Uri.parse(
        '${AppConstants.baseUrl}${AppConstants.validateSessionEndpoint}',
      );
      final response = await client
          .post(
            uri,
            headers: headers,
            body: jsonEncode({
              'user_id': user.id,
              'business_id': user.businessId,
              'location_id': locationId,
            }),
          )
          .timeout(const Duration(seconds: 6));
      final body = _tryDecodeMap(response.body);
      if (body['code'] == 'LICENSE_EXPIRED') {
        return body;
      }
    } catch (_) {}
    return null;
  }

  // ── Session helpers ───────────────────────────────
  /// Returns the stored JWT token, or null if not logged in.
  Future<String?> getToken() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(AppConstants.prefToken);
    } catch (_) {
      return null;
    }
  }

  /// Returns the stored [UserModel], or null if not logged in.
  Future<UserModel?> getStoredUser() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final json = prefs.getString(AppConstants.prefUser);
      if (json == null) return null;
      return UserModel.fromJsonString(json);
    } catch (_) {
      return null;
    }
  }

  /// Returns the current business ID from the stored session user, or null if not logged in.
  Future<String?> getBusinessId() async {
    final user = await getStoredUser();
    final biz = user?.businessId.trim();
    return (biz != null && biz.isNotEmpty) ? biz : null;
  }

  /// Returns the active committed location ID on this device, if any.
  Future<int?> getLocationId() async {
    final memLoc = LocationService.instance.currentLocationId;
    if (memLoc != null && memLoc > 0) return memLoc;

    try {
      final prefs = await SharedPreferences.getInstance();
      final rawId = prefs.getInt(AppConstants.prefLocationId);
      if (rawId != null && rawId > 0) return rawId;
    } catch (_) {}

    final termLoc = TerminalService.instance.current?.locationId;
    if (termLoc != null && termLoc > 0) return termLoc;
    return null;
  }

  /// Builds API headers populated with session Token, X-Business-Id, and X-Location-Id.
  Future<Map<String, String>> getAuthHeaders({
    bool isJson = false,
    int? locationIdOverride,
    bool includeLocationHeader = true,
  }) async {
    final token = await getToken();
    final bizId = await getBusinessId();
    int? locId;
    if (includeLocationHeader) {
      locId = (locationIdOverride != null && locationIdOverride > 0)
          ? locationIdOverride
          : await getLocationId();
    }
    return AppConstants.authedHeaders(
      token: token,
      businessId: bizId,
      locationId: locId,
      isJson: isJson,
    );
  }

  /// Clears active session credentials while retaining business identity and
  /// locally stored license expiration date for offline and startup checks.
  Future<void> logout({bool preserveLocation = false}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(AppConstants.prefToken);
    final userJson = prefs.getString(AppConstants.prefUser);
    if (userJson != null) {
      try {
        final map = jsonDecode(userJson) as Map<String, dynamic>;
        map['token'] = null;
        await prefs.setString(AppConstants.prefUser, jsonEncode(map));
      } catch (_) {}
    }
    activeUserNotifier.value = null;
    if (!preserveLocation) {
      await LocationService.instance.clearLocation();
    }
    await UserSqlite.instance.deactivateAllUsers();
    BusinessModuleService.instance.resetToDefault();
  }

  /// Updates the existing locally stored license expiration date inside [AppConstants.prefUser]
  /// in SharedPreferences without adding any SQLite column or duplicate storage.
  Future<void> updateStoredExpirationDate(String? expirationDate, {int? daysRemaining}) async {
    final prefs = await SharedPreferences.getInstance();
    final json = prefs.getString(AppConstants.prefUser);
    Map<String, dynamic> map;
    if (json != null && json.isNotEmpty) {
      try {
        map = jsonDecode(json) as Map<String, dynamic>;
      } catch (_) {
        map = <String, dynamic>{};
      }
    } else {
      map = <String, dynamic>{
        'id': 0,
        'business_id': '',
        'username': '',
        'email': '',
        'role': 'Staff',
        'status': 'Active',
      };
    }
    map['expiration_date'] = expirationDate;
    if (daysRemaining != null) {
      map['license_days_remaining'] = daysRemaining;
    }
    await prefs.setString(AppConstants.prefUser, jsonEncode(map));
  }

  /// Validates whether a license expiration date is reached or passed.
  /// A license that expires on a day runs out ON that day.
  /// Null, empty, or unparseable dates are considered NOT expired.
  bool isLicenseExpired(String? dateStr) {
    if (dateStr == null || dateStr.trim().isEmpty) return false;
    final text = dateStr.trim();
    DateTime? expDate;
    try {
      expDate = DateTime.parse(text);
    } catch (_) {
      final dmy = RegExp(r'^(\d{2})[-/](\d{2})[-/](\d{4})$').firstMatch(text);
      if (dmy != null) {
        expDate = DateTime.tryParse('${dmy.group(3)}-${dmy.group(2)}-${dmy.group(1)}');
      }
    }
    if (expDate == null) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final expiry = DateTime(expDate.year, expDate.month, expDate.day);
    return !expiry.isAfter(today);
  }

  /// Returns true if a session token exists in storage.
  Future<bool> isLoggedIn() async {
    final token = await getToken();
    return token != null && token.isNotEmpty;
  }
}
