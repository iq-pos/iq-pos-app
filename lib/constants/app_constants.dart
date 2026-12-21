import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// Centralized constants for the POS Flutter app.
class AppConstants {
  AppConstants._();

  // ── API ──────────────────────────────────────────
  static const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');

  // On Android emulators (e.g. MuMu Player), localhost refers to the emulator
  // itself, so route to the host machine via 10.0.2.2. Override at build time
  // with --dart-define=API_BASE_URL=https://your-server.example.com.
  // static String get baseUrl {
  //   if (_envBaseUrl.isNotEmpty) return _envBaseUrl;
  //   return (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
  //       ? 'http://10.0.2.2:5000'
  //       : 'http://localhost:5000';
  // }
  static const String baseUrl = 'https://admin.iqpos.in';
  // static const String baseUrl = 'https://unissued-facecloth-stole.ngrok-free.dev';
  /// Static fallback base URL used for Dynamic QR printing when no non-local URL is configured.
  // static const String dynamicQrBaseUrl = 'http://192.168.1.6:5173';
static const String dynamicQrBaseUrl = 'http://192.168.1.6:5173';
  
  static const String appUpdateLatestEndpoint = '/api/app-update/latest';
  static const String gitHubLatestReleaseApiUrl =
      'https://api.github.com/repos/iq-pos/iq-pos-app/releases/latest';
  static const String registerEndpoint = '/api/auth/register';
  static const String loginEndpoint = '/api/auth/login';
  static const String validateSessionEndpoint = '/api/auth/validate-session';

  /// Files a license renewal request. Reached from the License Expired popup,
  /// so it is authorised by the short-lived token that popup was handed rather
  /// than by a session — an expired customer has no session to use.
  static const String renewLicenseEndpoint = '/api/auth/renew-license';

  /// `$registrationEndpoint/<customerId>` — where a submitted registration has
  /// got to, so the waiting screen can answer "am I approved yet?".
  static const String registrationEndpoint = '/api/auth/registration';
  static const String accountEndpoint = '/api/account';
  static const String accountModulesEndpoint = '/api/account/modules';
  static const String changePasswordEndpoint = '/api/account/password';

  /// Headers that must accompany every request to [baseUrl].
  ///
  /// While [baseUrl] points at an ngrok free-tier tunnel, ngrok answers
  /// browser-originated requests with an HTML warning page (ERR_NGROK_6024)
  /// instead of proxying them. That page carries no `Access-Control-Allow-Origin`
  /// header, so the browser reports it as a CORS failure even though the
  /// backend itself allows all origins. `ngrok-skip-browser-warning` (any
  /// value) suppresses the interstitial.
  static const Map<String, String> apiHeaders = {
    'ngrok-skip-browser-warning': 'true',
  };

  /// [apiHeaders] plus a JSON content type, for requests that send a body.
  static const Map<String, String> jsonHeaders = {
    'Content-Type': 'application/json',
    'ngrok-skip-browser-warning': 'true',
  };

  /// Builds request headers including auth token, business ID, and optional location ID.
  static Map<String, String> authedHeaders({
    String? token,
    String? businessId,
    int? locationId,
    bool isJson = false,
  }) {
    final headers = <String, String>{
      'ngrok-skip-browser-warning': 'true',
    };
    if (isJson) {
      headers['Content-Type'] = 'application/json';
    }
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    if (businessId != null && businessId.isNotEmpty) {
      headers['X-Business-Id'] = businessId;
    }
    if (locationId != null && locationId > 0) {
      headers['X-Location-Id'] = locationId.toString();
    }
    return headers;
  }

  static const String locationsEndpoint = '/api/locations';
  static const String terminalsEndpoint = '/api/terminals';
  static const String sendReportEmailEndpoint = '/api/reports/send-email';
  static const String syncSettingsEndpoint = '/api/settings/sync';
  static const String printersEndpoint = '/api/printers';
  static const String syncPrintersEndpoint = '/api/printers/sync';
    static const String validateOfflineSyncStocksEndpoint = '/api/stocks/validate-offline-sync';

  // ── SharedPreferences Keys ───────────────────────
  static const String prefToken = 'auth_token';
  static const String prefUser = 'auth_user';

  /// The destination recipient email address configured in POS Settings.
  static const String prefReportRecipientEmail = 'report_recipient_email';

  /// Whether the Send Email feature is enabled across the app (default: false).
  static const String prefEnableSendEmail = 'enable_send_email';

  /// Selected operational branch ID & metadata. Committed atomically when
  /// a terminal is chosen on TerminalSelectionScreen.
  static const String prefLocationId = 'selected_location_id';
  static const String prefLocation = 'selected_location';

  /// Context key `"<businessId>:<locationId>"` identifying which branch's
  /// catalog, settings, printers, and floor plan are currently cached locally.
  static const String prefLastCachedLocationKey = 'last_cached_location_key';

  /// The terminal this device is acting as. Stored per device, not per user:
  /// the same login on the counter till and on a tablet is two terminals.
  static const String prefTerminal = 'selected_terminal';

  /// Permanently cached terminal & branch bindings retained across logout,
  /// session resets, and Online <-> Offline mode switches so Offline Mode can
  /// reuse the previously selected terminal and show cached terminals.
  static const String prefSavedTerminal = 'saved_terminal_persistent';
  static const String prefCachedTerminals = 'cached_terminals_list';
  static const String prefSavedLocation = 'saved_location_persistent';


  // ── Color Palette ────────────────────────────────
  static const Color backgroundDark = Color(0xFF0D1B2A);
  static const Color surfaceDark = Color(0xFF1A2B3C);
  static const Color cardDark = Color(0xFF1E3448);
  static const Color primary = Color(0xFF6366F1);      // Indigo
  static const Color primaryLight = Color(0xFF818CF8);
  static const Color accent = Color(0xFF14B8A6);       // Teal
  static const Color accentLight = Color(0xFF2DD4BF);
  static const Color textPrimary = Color(0xFFF1F5F9);
  static const Color textSecondary = Color(0xFF94A3B8);
  static const Color textHint = Color(0xFF64748B);
  static const Color error = Color(0xFFEF4444);
  static const Color success = Color(0xFF22C55E);
  static const Color borderColor = Color(0xFF2D4A6B);
  static const Color inputFill = Color(0xFF162032);

  // ── Gradients ────────────────────────────────────
  static const LinearGradient primaryGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF6366F1), Color(0xFF8B5CF6)],
  );

  static const LinearGradient accentGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF14B8A6), Color(0xFF06B6D4)],
  );

  static const LinearGradient backgroundGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFF0D1B2A), Color(0xFF0A1628)],
  );

  // ── POS Light Theme ──────────────────────────
  static const Color posGreen = Color(0xFF3DB83A);
  static const Color posGreenDark = Color(0xFF2A8328);
  static const Color posGreenLight = Color(0xFFEFF9EF);
  static const Color posGreenBorder = Color(0xFFBEF2BC);
  static const Color posBackground = Color(0xFFF5F7FA);
  static const Color posSurface = Color(0xFFFFFFFF);
  static const Color posBorder = Color(0xFFF0F0F0);
  static const Color posBorderMedium = Color(0xFFE0E0E0);
  static const Color posTextDark = Color(0xFF1C1C1E);
  static const Color posTextMedium = Color(0xFF6B7280);
  static const Color posTextLight = Color(0xFF9CA3AF);
  static const Color posRed = Color(0xFFEF4444);
  static const Color posRedLight = Color(0xFFFFF1F1);
  static const Color posOrange = Color(0xFFF59E0B);

  // ── Currency ─────────────────────────────────────
  static const String currencySymbol = '₹';

  // ── Helper Utilities ─────────────────────────────
  static double parseDouble(dynamic val, [double defaultValue = 0.0]) {
    if (val == null) return defaultValue;
    if (val is num) return val.toDouble();
    return double.tryParse(val.toString()) ?? defaultValue;
  }

  static int parseInt(dynamic val, [int defaultValue = 0]) {
    if (val == null) return defaultValue;
    if (val is int) return val;
    if (val is num) return val.toInt();
    return int.tryParse(val.toString()) ?? defaultValue;
  }

  /// Resolves an image path or URL into a reachable network URL using [baseUrl].
  /// Handles server-relative paths (/uploads/xxx), bare paths (uploads/xxx), legacy
  /// hosts (localhost/10.0.2.2/expired tunnels), and external URLs.
  static String? resolveImageUrl(String? url) {
    if (url == null) return null;
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;

    final uploadsIdx = trimmed.indexOf('/uploads/');
    if (uploadsIdx != -1) {
      final uploadPath = trimmed.substring(uploadsIdx);
      final cleanBase = baseUrl.endsWith('/')
          ? baseUrl.substring(0, baseUrl.length - 1)
          : baseUrl;
      return '$cleanBase$uploadPath';
    }

    if (trimmed.startsWith('uploads/')) {
      final cleanBase = baseUrl.endsWith('/')
          ? baseUrl.substring(0, baseUrl.length - 1)
          : baseUrl;
      return '$cleanBase/$trimmed';
    }

    // External absolute URL (e.g. https://cdn.example.com/pic.jpg)
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }

    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final cleanPath = trimmed.startsWith('/') ? trimmed : '/$trimmed';
    return '$cleanBase$cleanPath';
  }
}
