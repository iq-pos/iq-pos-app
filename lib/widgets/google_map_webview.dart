import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_windows/webview_windows.dart' as ww;

import '../constants/app_constants.dart';

/// Cross-platform embedded WebView for Google Maps HTML pages served by the
/// backend (`GET /maps/picker` and `GET /maps/route-viewer`).
///
/// Uses `webview_flutter` on Android and `webview_windows` (WebView2) on Windows.
class GoogleMapWebView extends StatefulWidget {
  final String url;
  final ValueChanged<Map<String, dynamic>>? onMessage;

  @visibleForTesting
  static WidgetBuilder? testBuilderOverride;

  const GoogleMapWebView({
    super.key,
    required this.url,
    this.onMessage,
  });

  @override
  State<GoogleMapWebView> createState() => _GoogleMapWebViewState();
}

class _GoogleMapWebViewState extends State<GoogleMapWebView> {
  wf.WebViewController? _androidCtrl;
  ww.WebviewController? _windowsCtrl;
  StreamSubscription<dynamic>? _winMsgSub;
  bool _ready = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (GoogleMapWebView.testBuilderOverride != null || kIsWeb) {
      _ready = true;
      return;
    }
    if (Platform.isAndroid) {
      _initAndroid();
    } else if (Platform.isWindows) {
      _initWindows();
    } else {
      _error = 'Embedded maps are supported on Android and Windows.';
    }
  }

  void _dispatchRawMessage(dynamic raw) {
    if (widget.onMessage == null || raw == null) return;
    try {
      final decoded = raw is String ? jsonDecode(raw) : raw;
      if (decoded is Map) {
        widget.onMessage!(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
  }

  void _initAndroid() {
    try {
      final ctrl = wf.WebViewController()
        ..setJavaScriptMode(wf.JavaScriptMode.unrestricted)
        ..setBackgroundColor(Colors.white)
        ..addJavaScriptChannel(
          'IQPosMapChannel',
          onMessageReceived: (msg) => _dispatchRawMessage(msg.message),
        )
        ..setNavigationDelegate(
          wf.NavigationDelegate(
            onPageFinished: (_) {
              if (mounted) setState(() => _ready = true);
            },
            onWebResourceError: (err) {
              if (mounted && !_ready) {
                setState(() => _error = err.description);
              }
            },
          ),
        )
        ..loadRequest(Uri.parse(widget.url));
      _androidCtrl = ctrl;
    } catch (e) {
      _error = 'Unable to initialize Android map view: $e';
    }
  }

  Future<void> _initWindows() async {
    try {
      final ctrl = ww.WebviewController();
      await ctrl.initialize();
      await ctrl.setBackgroundColor(Colors.white);
      await ctrl.setPopupWindowPolicy(ww.WebviewPopupWindowPolicy.deny);
      _winMsgSub = ctrl.webMessage.listen((msg) => _dispatchRawMessage(msg));
      await ctrl.loadUrl(widget.url);
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() {
        _windowsCtrl = ctrl;
        _ready = true;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error =
              'Unable to initialize Windows WebView2 map view. Ensure Microsoft Edge WebView2 Runtime is installed. ($e)';
        });
      }
    }
  }

  @override
  void dispose() {
    _winMsgSub?.cancel();
    _windowsCtrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final override = GoogleMapWebView.testBuilderOverride;
    if (override != null) {
      return override(context);
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.map_outlined, size: 42, color: AppConstants.posRed),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  color: AppConstants.posTextMedium,
                  height: 1.45,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      );
    }

    if (!kIsWeb && Platform.isAndroid && _androidCtrl != null) {
      return Stack(
        children: [
          wf.WebViewWidget(controller: _androidCtrl!),
          if (!_ready)
            const ColoredBox(
              color: Color(0xFFF8FAFC),
              child: Center(
                child: CircularProgressIndicator(color: AppConstants.posGreen),
              ),
            ),
        ],
      );
    }

    if (!kIsWeb && Platform.isWindows && _windowsCtrl != null && _ready) {
      return ww.Webview(_windowsCtrl!);
    }

    return const ColoredBox(
      color: Color(0xFFF8FAFC),
      child: Center(
        child: CircularProgressIndicator(color: AppConstants.posGreen),
      ),
    );
  }
}
