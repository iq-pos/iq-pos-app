import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../main.dart';
import '../utils/api_error_helper.dart';

/// Displays API, connectivity, and unexpected backend errors as a floating
/// left-side slider toast with built-in deduplication so concurrent failures or
/// multi-layer catch blocks never trigger stacked/duplicate popups.
class ApiErrorToaster {
  ApiErrorToaster._();

  static OverlayEntry? _currentEntry;
  static Timer? _dismissTimer;
  static DateTime? _lastShownAt;
  static String? _activeMessage;

  static const Duration _defaultDisplayDuration = Duration(seconds: 4, milliseconds: 500);
  static const Duration _defaultDedupWindow = Duration(seconds: 3);

  @visibleForTesting
  static Duration? overrideDisplayDuration;

  @visibleForTesting
  static Duration? overrideDedupWindow;

  @visibleForTesting
  static bool get isVisible => _currentEntry != null;

  @visibleForTesting
  static String? get activeMessage => _activeMessage;

  @visibleForTesting
  static void resetForTest() {
    dismiss();
    _lastShownAt = null;
    overrideDisplayDuration = null;
    overrideDedupWindow = null;
  }

  /// Shows a left-side sliding error toaster if [result] or [message]
  /// represents a standardized API/connectivity/backend failure.
  ///
  /// Returns `true` when the toaster was handled/triggered for a standard
  /// error, or `false` when the failure is an intentional 4xx business/validation
  /// message or non-API error that callers should render normally.
  static bool showIfStandardFailure(
    BuildContext? context, {
    Map<String, dynamic>? result,
    String? message,
  }) {
    if (result != null) {
      if (!ApiErrorHelper.isStandardFailureResult(result)) {
        return false;
      }
      final isOffline = result['offline'] == true ||
          result['errorType'] == 'offline' ||
          ApiErrorHelper.isOfflineMessage(result['message']?.toString());
      show(
        context,
        message: isOffline
            ? ApiErrorHelper.internetUnavailableMessage
            : ApiErrorHelper.standardErrorMessage,
        isOffline: isOffline,
      );
      return true;
    }

    if (ApiErrorHelper.shouldShowStandardError(message)) {
      final isOffline = ApiErrorHelper.isOfflineMessage(message) ||
          message?.trim() == ApiErrorHelper.internetUnavailableMessage;
      show(
        context,
        message: isOffline
            ? ApiErrorHelper.internetUnavailableMessage
            : ApiErrorHelper.standardErrorMessage,
        isOffline: isOffline,
      );
      return true;
    }

    return false;
  }

  /// Displays the left-side sliding toaster with [message] (defaults to
  /// connectivity error when [isOffline] is true, otherwise
  /// [ApiErrorHelper.standardErrorMessage]).
  static void show(
    BuildContext? context, {
    String? message,
    bool isOffline = false,
  }) {
    final fallbackMsg = isOffline
        ? ApiErrorHelper.internetUnavailableMessage
        : ApiErrorHelper.standardErrorMessage;
    final cleanMsg =
        (message == null || message.trim().isEmpty)
            ? fallbackMsg
            : message.trim();

    final now = DateTime.now();
    final dedupWindow = overrideDedupWindow ?? _defaultDedupWindow;
    final displayDuration = overrideDisplayDuration ?? _defaultDisplayDuration;

    // Deduplicate concurrent or back-to-back calls showing the same message
    if (_activeMessage == cleanMsg) {
      if (_currentEntry != null) {
        _resetDismissTimer(displayDuration);
        return;
      }
      if (_lastShownAt != null && now.difference(_lastShownAt!) < dedupWindow) {
        return;
      }
    }

    OverlayState? overlayState;
    if (context != null && context.mounted) {
      overlayState = Overlay.maybeOf(context, rootOverlay: true);
    }
    overlayState ??= POSApp.navigatorKey.currentState?.overlay;
    if (overlayState == null) return;

    dismiss();

    _activeMessage = cleanMsg;
    _lastShownAt = now;

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _LeftSlideErrorToaster(
        message: cleanMsg,
        isOffline: isOffline,
        onDismissed: () {
          if (_currentEntry == entry) {
            _lastShownAt = null;
            dismiss();
          }
        },
        onDetached: () {
          if (_currentEntry == entry) {
            _dismissTimer?.cancel();
            _dismissTimer = null;
            _currentEntry = null;
            _activeMessage = null;
          }
        },
      ),
    );

    _currentEntry = entry;
    overlayState.insert(entry);
    _resetDismissTimer(displayDuration);
  }

  static void _resetDismissTimer(Duration duration) {
    _dismissTimer?.cancel();
    _dismissTimer = Timer(duration, dismiss);
  }

  /// Dismisses any visible error toaster immediately.
  static void dismiss() {
    _dismissTimer?.cancel();
    _dismissTimer = null;
    final entry = _currentEntry;
    _currentEntry = null;
    _activeMessage = null;
    try {
      entry?.remove();
    } catch (_) {}
  }
}

class _LeftSlideErrorToaster extends StatefulWidget {
  final String message;
  final bool isOffline;
  final VoidCallback onDismissed;
  final VoidCallback onDetached;

  const _LeftSlideErrorToaster({
    required this.message,
    required this.isOffline,
    required this.onDismissed,
    required this.onDetached,
  });

  @override
  State<_LeftSlideErrorToaster> createState() => _LeftSlideErrorToasterState();
}

class _LeftSlideErrorToasterState extends State<_LeftSlideErrorToaster>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<Offset> _slideAnimation;
  late final Animation<double> _fadeAnimation;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 200),
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(-1.15, 0),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
    );
    _fadeAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOut,
    );
    _controller.forward();
  }

  @override
  void dispose() {
    widget.onDetached();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _animateClose() async {
    if (_closing) return;
    _closing = true;
    try {
      await _controller.reverse();
    } catch (_) {}
    widget.onDismissed();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final maxAllowedWidth = (media.size.width - 32).clamp(240.0, 420.0);
    final accentColor = widget.isOffline
        ? const Color(0xFFF59E0B)
        : const Color(0xFFEF4444);

    return Positioned(
      left: 16,
      bottom: media.viewInsets.bottom + media.padding.bottom + 24,
      child: Material(
        color: Colors.transparent,
        child: SlideTransition(
          position: _slideAnimation,
          child: FadeTransition(
            opacity: _fadeAnimation,
            child: Dismissible(
              key: const ValueKey('api_error_toaster_dismissible'),
              direction: DismissDirection.endToStart,
              onDismissed: (_) => widget.onDismissed(),
              child: Container(
                key: const Key('api_error_toaster'),
                width: maxAllowedWidth,
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: accentColor.withValues(alpha: 0.75),
                    width: 1.4,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                    BoxShadow(
                      color: accentColor.withValues(alpha: 0.16),
                      blurRadius: 12,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        width: 5,
                        color: accentColor,
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
                          child: Row(
                            children: [
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: accentColor.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                    color: accentColor.withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Icon(
                                  widget.isOffline
                                      ? Icons.wifi_off_rounded
                                      : Icons.error_outline_rounded,
                                  color: accentColor,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Text(
                                  widget.message,
                                  style: GoogleFonts.inter(
                                    color: const Color(0xFFF8FAFC),
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    height: 1.38,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                              const SizedBox(width: 4),
                              IconButton(
                                key: const Key('api_error_toaster_close'),
                                onPressed: _animateClose,
                                tooltip: 'Dismiss',
                                splashRadius: 18,
                                padding: const EdgeInsets.all(4),
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                icon: const Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
