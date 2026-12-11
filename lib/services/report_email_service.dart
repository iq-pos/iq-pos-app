import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_constants.dart';
import '../utils/api_error_helper.dart';
import 'auth_service.dart';

class ReportEmailResult {
  final bool success;
  final String message;

  const ReportEmailResult({
    required this.success,
    required this.message,
  });

  const ReportEmailResult.success(this.message) : success = true;
  const ReportEmailResult.failure(this.message) : success = false;
}

/// Service for configuring report recipient email and sending PDF reports via backend Gmail API.
class ReportEmailService {
  ReportEmailService._();
  static final ReportEmailService instance = ReportEmailService._();

  /// ValueNotifier exposing the current Enable Send Email state to listeners.
  final ValueNotifier<bool> isEmailEnabledNotifier = ValueNotifier<bool>(false);

  /// Check whether the Send Email functionality is enabled. Defaults to false.
  Future<bool> isSendEmailEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(AppConstants.prefEnableSendEmail) ?? false;
    isEmailEnabledNotifier.value = enabled;
    return enabled;
  }

  /// Store whether the Send Email feature is enabled.
  Future<bool> setSendEmailEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    final ok = await prefs.setBool(AppConstants.prefEnableSendEmail, enabled);
    if (ok) {
      isEmailEnabledNotifier.value = enabled;
    }
    return ok;
  }

  /// Retrieve the saved destination report recipient email address.
  Future<String?> getRecipientEmail() async {
    final prefs = await SharedPreferences.getInstance();
    final email = prefs.getString(AppConstants.prefReportRecipientEmail);
    return (email != null && email.trim().isNotEmpty) ? email.trim() : null;
  }

  /// Store the report recipient email address locally in SharedPreferences.
  Future<bool> saveRecipientEmail(String email) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.setString(AppConstants.prefReportRecipientEmail, email.trim());
  }

  /// Send a generated PDF report or order receipt to the configured recipient email via the backend.
  Future<ReportEmailResult> sendReportPdf({
    required File pdfFile,
    String? recipientEmail,
    String? businessId,
    String? subject,
    String? message,
    http.Client? httpClient,
  }) async {
    if (!pdfFile.existsSync()) {
      return const ReportEmailResult.failure('The selected report file does not exist on disk.');
    }

    // 1. Resolve recipient email
    final resolvedEmail = (recipientEmail != null && recipientEmail.trim().isNotEmpty)
        ? recipientEmail.trim()
        : await getRecipientEmail();

    if (resolvedEmail == null || resolvedEmail.isEmpty) {
      return const ReportEmailResult.failure(
        'Please configure a Report Recipient Email in Settings before sending.',
      );
    }

    final emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
    if (!emailRegex.hasMatch(resolvedEmail)) {
      return const ReportEmailResult.failure('Invalid recipient email format.');
    }

    // 2. Resolve business ID and auth session
    String resolvedBizId = businessId?.trim() ?? '';
    try {
      if (resolvedBizId.isEmpty) {
        final b = await AuthService.instance.getBusinessId();
        if (b != null && b.isNotEmpty) {
          resolvedBizId = b;
        }
      }
    } catch (_) {}

    if (resolvedBizId.isEmpty) {
      return const ReportEmailResult.failure(
        'Business ID is missing from current session. Please sign in again.',
      );
    }

    // 3. Prepare Multipart Request
    final client = httpClient ?? http.Client();
    try {
      final uri = Uri.parse('${AppConstants.baseUrl}${AppConstants.sendReportEmailEndpoint}');
      final request = http.MultipartRequest('POST', uri);

      // Headers
      final authHeaders = await AuthService.instance.getAuthHeaders();
      request.headers.addAll(authHeaders);
      request.headers['X-Business-Id'] = resolvedBizId;

      // Fields
      request.fields['business_id'] = resolvedBizId;
      request.fields['recipient_email'] = resolvedEmail;
      if (subject != null && subject.trim().isNotEmpty) {
        request.fields['subject'] = subject.trim();
      }
      if (message != null && message.trim().isNotEmpty) {
        request.fields['message'] = message.trim();
      }

      // File
      final bytes = await pdfFile.readAsBytes();
      final filename = path.basename(pdfFile.path);

      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: filename,
          contentType: MediaType('application', 'pdf'),
        ),
      );

      final streamed = await client.send(request).timeout(const Duration(seconds: 45));
      final response = await http.Response.fromStream(streamed);

      final parsed = ApiErrorHelper.fromHttpResponse(
        response,
        requireSuccessFlag: false,
      );
      if (response.statusCode >= 200 &&
          response.statusCode < 300 &&
          parsed['success'] != false) {
        final msg = ApiErrorHelper.sanitizeSuccessMessage(
          parsed['message'],
          'Report successfully emailed to $resolvedEmail.',
        );
        return ReportEmailResult.success(msg);
      } else {
        return ReportEmailResult.failure(
          parsed['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
        );
      }
    } catch (e) {
      final errMap = ApiErrorHelper.fromException(e);
      return ReportEmailResult.failure(
        errMap['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
      );
    } finally {
      if (httpClient == null) {
        client.close();
      }
    }
  }
}
