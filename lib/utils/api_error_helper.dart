import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Classifies API/network errors into connectivity failures vs general API
/// failures and prevents raw exceptions (`ClientException`, `SocketException`,
/// stack traces, SQL errors, or bare HTTP codes) from leaking to the UI.
enum ApiErrorKind {
  offline,
  apiError,
}

class ApiErrorHelper {
  ApiErrorHelper._();

  static const String standardErrorMessage =
      'Something went wrong. Please try again.';

  static const String internetUnavailableTitle =
      'Internet Connection Not Available';
  static const String internetUnavailableMessage =
      'Something Went Wrong. Check your Internet Connectivity and try again.';

  static const String somethingWentWrongTitle = 'Something Went Wrong';
  static const String somethingWentWrongMessage = standardErrorMessage;

  static const List<String> _offlineKeywords = [
    'socketexception',
    'failed host lookup',
    'connection refused',
    'network is unreachable',
    'connection reset',
    'connection timed out',
    'request timed out',
    'timed out',
    'timeout',
    'connection closed before full header',
    'software caused connection abort',
    'no route to host',
    'errno = 11001',
    'errno = 101',
    'errno = 111',
    'econnrefused',
    'econnreset',
    'econnaborted',
    'etimedout',
    'enotfound',
    'ehostunreach',
    'enetunreach',
    'clientexception',
    'xmlhttprequest',
    'failed to fetch',
    'internet connection not available',
    'internet connection is unavailable',
    'no internet connection',
    'unable to connect to the server',
    'unable to reach the server',
    'unable to reach server',
    'unable to reach the licensing service',
    'could not reach the server',
    'could not reach server',
    'error connecting to server',
    'network error',
    'connection error',
    'check your internet connectivity',
    'check your internet connection',
    'check your network connection',
    'check your connection',
  ];

  static const List<String> _technicalKeywords = [
    'clientexception',
    'socketexception',
    'timeoutexception',
    'handshakeexception',
    'formatexception',
    'httpexception',
    'xmlhttprequest',
    'failed host lookup',
    'connection refused',
    'network is unreachable',
    'error connecting to server',
    'error processing refund',
    'error loading coupons',
    'error looking up customer',
    'error saving customer',
    'error processing top-up',
    'error updating product',
    'failed to save to server',
    'saved locally in sqlite, but failed',
    'error updating floor plan:',
    'error saving',
    'network error',
    'connection error',
    'unable to connect to the server',
    'unable to reach',
    'unexpected server response',
    'received an unexpected response',
    'unexpected response format from server',
    'unexpected response from server',
    'invalid response received from',
    'could not validate coupon with the server',
    'failed to start background report generation',
    'failed to download generated pdf report',
    'failed to retrieve generated report data',
    'background report status unavailable',
    'could not download pdf report from server',
    'failed to send email (',
    'upload failed (',
    'lookup failed (',
    'failed to fetch credit transactions (',
    'server error (',
    'server error:',
    'server returned http',
    '502 bad gateway',
    '503 service unavailable',
    '504 gateway',
    '<!doctype',
    '<html',
    'errno =',
    'os error:',
    'stack trace',
    'sqlstate',
    'sqlmessage',
    'sequelize',
    'syntaxerror',
    'typeerror',
    'exception:',
  ];

  static final RegExp _mysqlErrorCodePattern = RegExp(r'\bER_[A-Z0-9_]+');

  static bool _containsAny(String text, List<String> needles) {
    final lower = text.toLowerCase();
    for (final needle in needles) {
      if (lower.contains(needle)) return true;
    }
    return false;
  }

  /// Returns true when [message] matches the standardized error or connectivity string.
  static bool isStandardErrorMessage(String? message) {
    if (message == null) return false;
    final trimmed = message.trim();
    return trimmed == standardErrorMessage ||
        trimmed == internetUnavailableMessage ||
        trimmed == somethingWentWrongMessage;
  }

  /// Returns true when [error] indicates the device is offline or cannot reach
  /// the server (SocketException, TimeoutException, DNS failure, ClientException, etc.).
  static bool isOfflineException(Object error) {
    if (error is SocketException ||
        error is TimeoutException ||
        error is HandshakeException ||
        error is http.ClientException) {
      return true;
    }
    return _containsAny(error.toString(), _offlineKeywords);
  }

  /// Returns true when [message] contains offline/connectivity failure cues.
  static bool isOfflineMessage(String? message) {
    if (message == null || message.trim().isEmpty) return false;
    return _containsAny(message, _offlineKeywords);
  }

  /// Returns true when [message] contains raw exception or technical details
  /// that should never be displayed directly to end users.
  static bool isTechnicalErrorMessage(String? message) {
    if (message == null) return false;
    final trimmed = message.trim();
    if (trimmed.isEmpty) return false;
    if (_containsAny(trimmed, _technicalKeywords)) return true;
    if (_mysqlErrorCodePattern.hasMatch(trimmed)) return true;
    if (RegExp(r'^(HTTP|Status)\s+\d{3}$', caseSensitive: false)
        .hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'^Server returned HTTP\s+\d{3}', caseSensitive: false)
        .hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'\(HTTP\s+\d{3}\)', caseSensitive: false).hasMatch(trimmed)) {
      return true;
    }
    return false;
  }

  /// Returns true when [message] represents a connectivity error, backend/API
  /// failure, or technical exception that should display [standardErrorMessage].
  static bool shouldShowStandardError(String? message) {
    if (message == null) return false;
    final trimmed = message.trim();
    if (trimmed.isEmpty) return false;
    return isStandardErrorMessage(trimmed) ||
        isOfflineMessage(trimmed) ||
        isTechnicalErrorMessage(trimmed) ||
        trimmed ==
            'Something went wrong. Please check the internet connection and try again.' ||
        trimmed == 'Unable to complete your request right now. Please try again.' ||
        trimmed == 'Please check your internet connection and try again.' ||
        trimmed == 'Internet connection is unavailable.' ||
        trimmed == 'Something went wrong. Please try again.' ||
        trimmed == 'No Internet Connection' ||
        trimmed == 'No Internet Connection. Please check your network connection.';
  }

  /// Returns true when a service result map represents a standardized API,
  /// network, timeout, or backend failure (rather than a specific 4xx domain validation).
  static bool isStandardFailureResult(Map<String, dynamic> result) {
    if (result['success'] == true) return false;
    if (result['offline'] == true ||
        result['errorType'] == 'offline' ||
        result['isStandardError'] == true) {
      return true;
    }
    final statusCode = result['statusCode'];
    if (statusCode is int && statusCode >= 500) {
      return true;
    }
    final msg = result['message']?.toString() ?? result['error']?.toString();
    return shouldShowStandardError(msg);
  }

  /// Sanitizes an error message coming from a backend response or exception catch:
  /// - Connectivity failures, `statusCode >= 500`, and technical/raw exception text
  ///   always normalize to [standardErrorMessage].
  /// - Clean 4xx validation / business messages are preserved intact.
  static String sanitizeFailureMessage(
    String? rawMessage, {
    int? statusCode,
    bool isConnectivityError = false,
  }) {
    if (isConnectivityError) {
      return internetUnavailableMessage;
    }
    if (statusCode != null && statusCode >= 500) {
      return standardErrorMessage;
    }
    final trimmed = rawMessage?.trim() ?? '';
    if (trimmed.isEmpty) {
      return standardErrorMessage;
    }
    if (isOfflineMessage(trimmed) || trimmed == internetUnavailableMessage) {
      return internetUnavailableMessage;
    }
    if (shouldShowStandardError(trimmed)) {
      return standardErrorMessage;
    }
    return trimmed;
  }

  /// Classifies a service result map into [ApiErrorKind.offline] or
  /// [ApiErrorKind.apiError].
  static ApiErrorKind classifyResult(Map<String, dynamic> result) {
    if (result['offline'] == true || result['errorType'] == 'offline') {
      return ApiErrorKind.offline;
    }
    if (isOfflineMessage(result['message']?.toString())) {
      return ApiErrorKind.offline;
    }
    return ApiErrorKind.apiError;
  }

  /// Converts a caught exception into a consistent failure map.
  static Map<String, dynamic> fromException(
    Object error, {
    Map<String, dynamic>? extra,
  }) {
    final offline = isOfflineException(error);
    return {
      'success': false,
      'offline': offline,
      'errorType': offline ? 'offline' : 'api_error',
      'isStandardError': true,
      'message': offline
          ? internetUnavailableMessage
          : somethingWentWrongMessage,
      ...?extra,
    };
  }

  /// Parses an [http.Response] safely into a result map without throwing
  /// [FormatException] or leaking raw server/HTTP technical strings.
  static Map<String, dynamic> fromHttpResponse(
    http.Response response, {
    bool preserveBusinessMessage = true,
    bool requireSuccessFlag = true,
  }) {
    Map<String, dynamic>? decoded;
    try {
      final rawText = response.bodyBytes.isNotEmpty
          ? utf8.decode(response.bodyBytes, allowMalformed: true)
          : response.body;
      final raw = jsonDecode(rawText);
      if (raw is Map<String, dynamic>) {
        decoded = raw;
      } else if (raw is Map) {
        decoded = Map<String, dynamic>.from(raw);
      }
    } catch (_) {
      decoded = null;
    }

    final okStatus = response.statusCode >= 200 && response.statusCode < 300;
    if (decoded == null) {
      return {
        'success': false,
        'offline': false,
        'errorType': 'api_error',
        'isStandardError': true,
        'statusCode': response.statusCode,
        'message': standardErrorMessage,
      };
    }

    if (okStatus &&
        (decoded['success'] == true ||
            (!requireSuccessFlag && decoded['success'] != false))) {
      return decoded;
    }

    if (response.statusCode >= 500) {
      return {
        ...decoded,
        'success': false,
        'offline': false,
        'errorType': 'api_error',
        'isStandardError': true,
        'statusCode': response.statusCode,
        'message': standardErrorMessage,
      };
    }

    final rawMsg = decoded['message']?.toString().trim() ?? '';
    final isStandard = !preserveBusinessMessage ||
        rawMsg.isEmpty ||
        shouldShowStandardError(rawMsg);

    final safeMsg = isStandard ? standardErrorMessage : rawMsg;

    return {
      ...decoded,
      'success': false,
      'offline': false,
      'errorType': 'api_error',
      'isStandardError': isStandard,
      'statusCode': response.statusCode,
      'message': safeMsg,
    };
  }

  /// Returns a safe user-facing success string, falling back when [rawMessage]
  /// is null, empty, or contains technical details.
  static String sanitizeSuccessMessage(dynamic rawMessage, String fallback) {
    final text = rawMessage?.toString().trim() ?? '';
    if (text.isEmpty || isTechnicalErrorMessage(text)) {
      return fallback;
    }
    return text;
  }
}
