import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../utils/api_error_helper.dart';
import 'api_error_toaster.dart';

/// Displays standardized API/connectivity errors via the left-side sliding
/// [ApiErrorToaster], while keeping non-technical 4xx business/validation
/// messages intact when surfaced explicitly.
Future<void> showApiErrorDialog(
  BuildContext context, {
  required ApiErrorKind kind,
  String? title,
  String? message,
}) {
  if (!context.mounted) return Future.value();

  final isOffline = kind == ApiErrorKind.offline;
  final trimmed = message?.trim() ?? '';

  if (isOffline ||
      trimmed.isEmpty ||
      ApiErrorHelper.shouldShowStandardError(trimmed)) {
    final offlineErr = isOffline ||
        ApiErrorHelper.isOfflineMessage(trimmed) ||
        trimmed == ApiErrorHelper.internetUnavailableMessage;
    ApiErrorToaster.show(
      context,
      message: offlineErr
          ? ApiErrorHelper.internetUnavailableMessage
          : ApiErrorHelper.standardErrorMessage,
      isOffline: offlineErr,
    );
    return Future.value();
  }

  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _ApiErrorDialog(
      isOffline: false,
      title: title ?? ApiErrorHelper.somethingWentWrongTitle,
      message: trimmed,
    ),
  );
}

/// Classifies [result] using [ApiErrorHelper].
///
/// - For connectivity failures, timeouts, 5xx errors, or backend standardized
///   errors (`Something went wrong. Please check the internet connection and try again.`),
///   displays the left-side sliding [ApiErrorToaster].
/// - For intentional 4xx domain/validation errors, displays the backend's
///   validation message cleanly.
Future<void> showApiErrorPopupFromResult(
  BuildContext context,
  Map<String, dynamic> result,
) {
  if (!context.mounted) return Future.value();

  if (ApiErrorToaster.showIfStandardFailure(context, result: result)) {
    return Future.value();
  }

  final msg = result['message']?.toString().trim() ?? '';
  if (msg.isEmpty) {
    ApiErrorToaster.show(context);
    return Future.value();
  }

  return showDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => _ApiErrorDialog(
      isOffline: false,
      title: ApiErrorHelper.somethingWentWrongTitle,
      message: msg,
    ),
  );
}

class _ApiErrorDialog extends StatelessWidget {
  final bool isOffline;
  final String title;
  final String message;

  const _ApiErrorDialog({
    required this.isOffline,
    required this.title,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    final accentColor =
        isOffline ? const Color(0xFFD97706) : AppConstants.posRed;
    final badgeBg =
        isOffline ? const Color(0xFFFEF3C7) : const Color(0xFFFEE2E2);
    final badgeBorder =
        isOffline ? const Color(0xFFFDE68A) : const Color(0xFFFECACA);
    final icon =
        isOffline ? Icons.wifi_off_rounded : Icons.error_outline_rounded;

    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 12),
      contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
      actionsPadding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
      title: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: badgeBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: badgeBorder),
            ),
            child: Icon(icon, color: accentColor, size: 24),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w700,
                fontSize: 16.5,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppConstants.posBorder),
          ),
          child: Text(
            message,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              color: AppConstants.posTextMedium,
              height: 1.45,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ),
      actions: [
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: () => Navigator.of(context).pop(),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text(
              'OK',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w700,
                fontSize: 13.5,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ),
      ],
    );
  }
}
