import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:webview_flutter/webview_flutter.dart' as wf;
import 'package:webview_windows/webview_windows.dart' as ww;

import '../constants/app_constants.dart';
import '../services/maps_config_service.dart';
import '../utils/geo_helper.dart';

enum EmbeddedMapMode {
  picker,
  dualMarkers,
}

/// Embedded Map widget rendered inside IQ POS via platform WebView:
/// - Windows desktop: `webview_windows` (Edge WebView2)
/// - Android / iOS: `webview_flutter`
///
/// Uses Google Maps JS API when `GOOGLE_MAPS_API_KEY` is configured, and
/// automatically uses key-free embedded Leaflet + CARTO basemaps + Nominatim/Photon
/// search when no API key is configured. Zero external browser redirects, no routing.
class EmbeddedGoogleMap extends StatefulWidget {
  final EmbeddedMapMode mode;

  // Picker mode props
  final double? initialLatitude;
  final double? initialLongitude;
  final void Function(double latitude, double longitude)? onLocationSelected;

  // Dual-marker mode props
  final double? restaurantLatitude;
  final double? restaurantLongitude;
  final String restaurantTitle;
  final double? customerLatitude;
  final double? customerLongitude;
  final String customerTitle;

  final String? apiKeyOverride;

  const EmbeddedGoogleMap({
    super.key,
    required this.mode,
    this.initialLatitude,
    this.initialLongitude,
    this.onLocationSelected,
    this.restaurantLatitude,
    this.restaurantLongitude,
    this.restaurantTitle = 'Restaurant Location',
    this.customerLatitude,
    this.customerLongitude,
    this.customerTitle = 'Customer Delivery Location',
    this.apiKeyOverride,
  });

  @override
  State<EmbeddedGoogleMap> createState() => _EmbeddedGoogleMapState();
}

class _EmbeddedGoogleMapState extends State<EmbeddedGoogleMap> {
  bool _loading = true;
  String? _error;
  String _apiKey = '';

  // Windows WebView2 controller
  ww.WebviewController? _winController;
  StreamSubscription? _winMsgSub;
  bool _winReady = false;

  // Mobile WebView controller
  wf.WebViewController? _mobileController;

  bool get _isWindows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  @override
  void initState() {
    super.initState();
    _initMap();
  }

  @override
  void didUpdateWidget(covariant EmbeddedGoogleMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    final coordsChanged = oldWidget.mode != widget.mode ||
        oldWidget.initialLatitude != widget.initialLatitude ||
        oldWidget.initialLongitude != widget.initialLongitude ||
        oldWidget.restaurantLatitude != widget.restaurantLatitude ||
        oldWidget.restaurantLongitude != widget.restaurantLongitude ||
        oldWidget.customerLatitude != widget.customerLatitude ||
        oldWidget.customerLongitude != widget.customerLongitude ||
        oldWidget.restaurantTitle != widget.restaurantTitle ||
        oldWidget.customerTitle != widget.customerTitle;

    if (coordsChanged) {
      _reloadHtmlContent();
    }
  }

  @override
  void dispose() {
    _winMsgSub?.cancel();
    _winController?.dispose();
    super.dispose();
  }

  Future<void> _initMap() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final override = widget.apiKeyOverride?.trim();
    final key = (override != null && override.isNotEmpty)
        ? override
        : await MapsConfigService.instance.getGoogleMapsApiKey();

    if (!mounted) return;
    _apiKey = key;

    if (_isWindows) {
      await _initWindowsWebView();
    } else {
      await _initMobileWebView();
    }
  }

  Future<void> _initWindowsWebView() async {
    try {
      final version = await ww.WebviewController.getWebViewVersion();
      if (version == null || version.isEmpty) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error =
              'Microsoft Edge WebView2 Runtime is required to display the embedded map on Windows.';
        });
        return;
      }

      final controller = ww.WebviewController();
      await controller.initialize();
      await controller.setPopupWindowPolicy(ww.WebviewPopupWindowPolicy.deny);
      await controller.setBackgroundColor(Colors.white);

      _winMsgSub?.cancel();
      _winMsgSub = controller.webMessage.listen(_handleIncomingJsMessage);

      await controller.loadStringContent(_buildActiveHtml());
      if (!mounted) {
        controller.dispose();
        return;
      }
      setState(() {
        _winController = controller;
        _winReady = true;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Unable to initialize embedded map view: $e';
      });
    }
  }

  Future<void> _initMobileWebView() async {
    try {
      final controller = wf.WebViewController()
        ..setJavaScriptMode(wf.JavaScriptMode.unrestricted)
        ..setBackgroundColor(Colors.white)
        ..setNavigationDelegate(
          wf.NavigationDelegate(
            onNavigationRequest: (request) {
              final url = request.url;
              if (url.startsWith('about:') ||
                  url.startsWith('data:') ||
                  url.startsWith(AppConstants.baseUrl)) {
                return wf.NavigationDecision.navigate;
              }
              return wf.NavigationDecision.prevent;
            },
          ),
        )
        ..addJavaScriptChannel(
          'IqPosMapChannel',
          onMessageReceived: (message) {
            try {
              final decoded = jsonDecode(message.message);
              _handleIncomingJsMessage(decoded);
            } catch (_) {}
          },
        );

      await controller.loadHtmlString(
        _buildActiveHtml(),
        baseUrl: AppConstants.baseUrl,
      );
      if (!mounted) return;
      setState(() {
        _mobileController = controller;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Unable to initialize embedded map view: $e';
      });
    }
  }

  String _buildActiveHtml() {
    if (_apiKey.isNotEmpty) {
      return _buildGoogleMapsHtml(_apiKey);
    }
    return _buildLeafletHtml();
  }

  Future<void> _reloadHtmlContent() async {
    final html = _buildActiveHtml();
    try {
      if (_isWindows && _winController != null && _winReady) {
        await _winController!.loadStringContent(html);
      } else if (!_isWindows && _mobileController != null) {
        await _mobileController!.loadHtmlString(html, baseUrl: AppConstants.baseUrl);
      }
    } catch (_) {}
  }

  Future<void> _runJs(String script) async {
    try {
      if (_isWindows && _winController != null && _winReady) {
        await _winController!.executeScript(script);
      } else if (!_isWindows && _mobileController != null) {
        await _mobileController!.runJavaScript(script);
      }
    } catch (_) {}
  }

  void _handleIncomingJsMessage(dynamic payload) {
    if (payload is! Map) return;
    final type = payload['type']?.toString();
    if (type == 'location_picked') {
      final lat = GeoHelper.parseNullableCoord(payload['latitude']);
      final lng = GeoHelper.parseNullableCoord(payload['longitude']);
      if (GeoHelper.isValidLatLng(lat, lng)) {
        widget.onLocationSelected?.call(lat!, lng!);
      }
    } else if (type == 'search_query') {
      final query = payload['query']?.toString() ?? '';
      _handleSearchQuery(query);
    } else if (type == 'map_error') {
      final msg = payload['message']?.toString();
      if (mounted && msg != null && msg.isNotEmpty) {
        setState(() => _error = msg);
      }
    }
  }

  Future<void> _handleSearchQuery(String query) async {
    final results = await MapsConfigService.instance.searchLocations(query);
    if (!mounted) return;
    final payloadJson = jsonEncode(results);
    await _runJs('window.receiveSearchResults && window.receiveSearchResults($payloadJson);');
  }

  Map<String, dynamic> _buildConfigMap() {
    return <String, dynamic>{
      'mode': widget.mode == EmbeddedMapMode.picker ? 'picker' : 'dual',
      'initialLat': GeoHelper.isValidLatLng(widget.initialLatitude, widget.initialLongitude)
          ? widget.initialLatitude
          : null,
      'initialLng': GeoHelper.isValidLatLng(widget.initialLatitude, widget.initialLongitude)
          ? widget.initialLongitude
          : null,
      'restaurantLat': GeoHelper.isValidLatLng(widget.restaurantLatitude, widget.restaurantLongitude)
          ? widget.restaurantLatitude
          : null,
      'restaurantLng': GeoHelper.isValidLatLng(widget.restaurantLatitude, widget.restaurantLongitude)
          ? widget.restaurantLongitude
          : null,
      'restaurantTitle': widget.restaurantTitle,
      'customerLat': GeoHelper.isValidLatLng(widget.customerLatitude, widget.customerLongitude)
          ? widget.customerLatitude
          : null,
      'customerLng': GeoHelper.isValidLatLng(widget.customerLatitude, widget.customerLongitude)
          ? widget.customerLongitude
          : null,
      'customerTitle': widget.customerTitle,
    };
  }

  String _buildLeafletHtml() {
    final escapedConfig = jsonEncode(_buildConfigMap()).replaceAll('</', '<\\/');

    return '''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>IQ POS Map</title>
  <link rel="stylesheet" href="https://unpkg.com/leaflet@1.9.4/dist/leaflet.css" />
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    html, body { width: 100%; height: 100%; overflow: hidden; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; background: #f8fafc; }
    #map { width: 100%; height: 100%; }
    .search-wrap {
      position: absolute;
      top: 12px;
      left: 52px;
      right: 14px;
      max-width: 440px;
      z-index: 1000;
    }
    .search-bar {
      display: flex;
      gap: 6px;
      background: #ffffff;
      padding: 6px;
      border-radius: 10px;
      box-shadow: 0 4px 14px rgba(15, 23, 42, 0.16);
      border: 1px solid #e2e8f0;
    }
    .search-bar input {
      flex: 1;
      border: none;
      outline: none;
      font-size: 13px;
      padding: 6px 8px;
      color: #0f172a;
      background: transparent;
      min-width: 0;
    }
    .search-bar button {
      border: none;
      background: #16a34a;
      color: #ffffff;
      font-size: 12.5px;
      font-weight: 700;
      padding: 6px 12px;
      border-radius: 7px;
      cursor: pointer;
      white-space: nowrap;
    }
    .search-bar button:hover { background: #15803d; }
    .results-box {
      margin-top: 6px;
      background: #ffffff;
      border-radius: 10px;
      border: 1px solid #cbd5e1;
      box-shadow: 0 8px 20px rgba(15, 23, 42, 0.15);
      max-height: 170px;
      overflow-y: auto;
      display: none;
    }
    .result-item {
      display: block;
      width: 100%;
      text-align: left;
      border: none;
      border-bottom: 1px solid #f1f5f9;
      background: #ffffff;
      padding: 8px 10px;
      font-size: 12px;
      font-weight: 600;
      color: #0f172a;
      cursor: pointer;
    }
    .result-item:hover { background: #f0fdf4; }
    .result-empty {
      padding: 9px 10px;
      font-size: 12px;
      font-weight: 600;
      color: #b91c1c;
    }
    .coord-pill {
      position: absolute;
      bottom: 14px;
      left: 12px;
      z-index: 1000;
      background: rgba(15, 23, 42, 0.88);
      color: #ffffff;
      padding: 7px 12px;
      border-radius: 8px;
      font-size: 12px;
      font-weight: 600;
      box-shadow: 0 2px 10px rgba(0, 0, 0, 0.2);
    }
    .legend {
      position: absolute;
      top: 12px;
      right: 12px;
      z-index: 1000;
      display: flex;
      gap: 12px;
      align-items: center;
      background: rgba(255, 255, 255, 0.96);
      padding: 8px 12px;
      border-radius: 10px;
      border: 1px solid #e2e8f0;
      box-shadow: 0 3px 12px rgba(15, 23, 42, 0.12);
      font-size: 12px;
      font-weight: 700;
      color: #0f172a;
    }
    .legend-item { display: flex; align-items: center; gap: 6px; }
    .dot { width: 10px; height: 10px; border-radius: 50%; display: inline-block; }
    .dot-rest { background: #16a34a; }
    .dot-cust { background: #dc2626; }
  </style>
</head>
<body>
  <div id="picker-ui" class="search-wrap" style="display:none;">
    <div class="search-bar">
      <input id="search-input" type="text" placeholder="Search restaurant address or landmark..." />
      <button id="search-btn" type="button">Search</button>
    </div>
    <div id="results-box" class="results-box"></div>
  </div>
  <div id="dual-legend" class="legend" style="display:none;"></div>
  <div id="coord-pill" class="coord-pill" style="display:none;">Search or click on the map to set pin</div>
  <div id="map"></div>

  <script src="https://unpkg.com/leaflet@1.9.4/dist/leaflet.js"></script>
  <script>
    var CFG = $escapedConfig;

    function notifyHost(payload) {
      try {
        if (window.chrome && window.chrome.webview && window.chrome.webview.postMessage) {
          window.chrome.webview.postMessage(payload);
        } else if (window.IqPosMapChannel && window.IqPosMapChannel.postMessage) {
          window.IqPosMapChannel.postMessage(JSON.stringify(payload));
        }
      } catch (e) {}
    }

    function escapeHtml(str) {
      return String(str || '')
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;');
    }

    function makePin(color, text) {
      return L.divIcon({
        className: 'iqpos-pin',
        html: '<div style="width:28px;height:28px;border-radius:50% 50% 50% 0;background:' + color + ';border:2.5px solid #ffffff;box-shadow:0 3px 10px rgba(15,23,42,0.35);transform:rotate(-45deg);display:flex;align-items:center;justify-content:center;"><span style="transform:rotate(45deg);color:#ffffff;font-weight:800;font-size:11px;line-height:1;">' + escapeHtml(text) + '</span></div>',
        iconSize: [28, 28],
        iconAnchor: [14, 28],
        popupAnchor: [0, -28]
      });
    }

    (function initLeafletMap() {
      if (typeof L === 'undefined') {
        notifyHost({ type: 'map_error', message: 'Unable to load map library. Check internet connection and retry.' });
        return;
      }

      if (CFG.mode === 'picker') {
        document.getElementById('picker-ui').style.display = 'block';
        var pill = document.getElementById('coord-pill');
        pill.style.display = 'block';

        var hasInit = typeof CFG.initialLat === 'number' && typeof CFG.initialLng === 'number';
        var map = L.map('map', {
          center: hasInit ? [CFG.initialLat, CFG.initialLng] : [20.5937, 78.9629],
          zoom: hasInit ? 16 : 4,
          zoomControl: true
        });

        L.tileLayer('https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}{r}.png', {
          attribution: '&copy; OpenStreetMap &copy; CARTO',
          subdomains: 'abcd',
          maxZoom: 20
        }).addTo(map);

        map.getContainer().addEventListener('click', function(e) {
          if (e.target && e.target.closest && e.target.closest('.leaflet-control-attribution a')) {
            e.preventDefault();
          }
        });

        var marker = null;
        var resultsBox = document.getElementById('results-box');
        var input = document.getElementById('search-input');
        var searchBtn = document.getElementById('search-btn');

        function updateSelected(lat, lng) {
          var cleanLat = Number(Number(lat).toFixed(7));
          var cleanLng = Number(Number(lng).toFixed(7));
          pill.textContent = 'Selected: ' + cleanLat.toFixed(6) + ', ' + cleanLng.toFixed(6) + ' (drag marker to fine-tune)';
          notifyHost({ type: 'location_picked', latitude: cleanLat, longitude: cleanLng });
        }

        function setMarker(lat, lng, shouldPan) {
          var cleanLat = Number(Number(lat).toFixed(7));
          var cleanLng = Number(Number(lng).toFixed(7));
          if (!marker) {
            marker = L.marker([cleanLat, cleanLng], {
              draggable: true,
              icon: makePin('#059669', 'R')
            }).addTo(map);
            marker.on('dragend', function() {
              var ll = marker.getLatLng();
              updateSelected(ll.lat, ll.lng);
            });
          } else {
            marker.setLatLng([cleanLat, cleanLng]);
          }
          if (shouldPan) {
            map.setView([cleanLat, cleanLng], Math.max(map.getZoom() || 0, 16));
          }
          updateSelected(cleanLat, cleanLng);
        }

        if (hasInit) {
          setMarker(CFG.initialLat, CFG.initialLng, false);
        }

        map.on('click', function(ev) {
          resultsBox.style.display = 'none';
          setMarker(ev.latlng.lat, ev.latlng.lng, false);
        });

        function triggerSearch() {
          var q = (input.value || '').trim();
          if (q.length < 2) return;
          searchBtn.textContent = '...';
          searchBtn.disabled = true;
          notifyHost({ type: 'search_query', query: q });
        }

        window.receiveSearchResults = function(results) {
          searchBtn.textContent = 'Search';
          searchBtn.disabled = false;
          resultsBox.innerHTML = '';
          if (!Array.isArray(results) || results.length === 0) {
            resultsBox.innerHTML = '<div class="result-empty">No matches found. Try a broader query or click on the map.</div>';
            resultsBox.style.display = 'block';
            return;
          }
          results.forEach(function(item) {
            var btn = document.createElement('button');
            btn.type = 'button';
            btn.className = 'result-item';
            btn.textContent = item.label;
            btn.onclick = function() {
              setMarker(item.latitude, item.longitude, true);
              resultsBox.style.display = 'none';
            };
            resultsBox.appendChild(btn);
          });
          resultsBox.style.display = 'block';
          setMarker(results[0].latitude, results[0].longitude, true);
        };

        searchBtn.addEventListener('click', triggerSearch);
        input.addEventListener('keydown', function(e) {
          if (e.key === 'Enter') {
            e.preventDefault();
            triggerSearch();
          }
        });

        setTimeout(function() { map.invalidateSize(); }, 120);
      } else {
        var hasRest = typeof CFG.restaurantLat === 'number' && typeof CFG.restaurantLng === 'number';
        var hasCust = typeof CFG.customerLat === 'number' && typeof CFG.customerLng === 'number';
        var legend = document.getElementById('dual-legend');
        var legendHtml = '';
        if (hasRest) legendHtml += '<div class="legend-item"><span class="dot dot-rest"></span><span>Restaurant</span></div>';
        if (hasCust) legendHtml += '<div class="legend-item"><span class="dot dot-cust"></span><span>Customer</span></div>';
        if (legendHtml) {
          legend.innerHTML = legendHtml;
          legend.style.display = 'flex';
        }

        var fallbackCenter = hasRest
          ? [CFG.restaurantLat, CFG.restaurantLng]
          : (hasCust ? [CFG.customerLat, CFG.customerLng] : [20.5937, 78.9629]);

        var dualMap = L.map('map', {
          center: fallbackCenter,
          zoom: 15,
          zoomControl: true
        });

        L.tileLayer('https://{s}.basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}{r}.png', {
          attribution: '&copy; OpenStreetMap &copy; CARTO',
          subdomains: 'abcd',
          maxZoom: 20
        }).addTo(dualMap);

        dualMap.getContainer().addEventListener('click', function(e) {
          if (e.target && e.target.closest && e.target.closest('.leaflet-control-attribution a')) {
            e.preventDefault();
          }
        });

        var points = [];

        if (hasRest) {
          var restPt = [CFG.restaurantLat, CFG.restaurantLng];
          L.marker(restPt, { icon: makePin('#16a34a', 'R') })
            .addTo(dualMap)
            .bindPopup('<div style="font-size:12px;font-weight:700;color:#065f46;">Restaurant</div><div style="font-size:12px;">' + escapeHtml(CFG.restaurantTitle) + '</div>');
          points.push(restPt);
        }

        if (hasCust) {
          var custPt = [CFG.customerLat, CFG.customerLng];
          L.marker(custPt, { icon: makePin('#dc2626', 'C') })
            .addTo(dualMap)
            .bindPopup('<div style="font-size:12px;font-weight:700;color:#991b1b;">Customer</div><div style="font-size:12px;">' + escapeHtml(CFG.customerTitle) + '</div>');
          points.push(custPt);
        }

        if (points.length >= 2) {
          var bounds = L.latLngBounds(points);
          dualMap.fitBounds(bounds, { padding: [56, 56], maxZoom: 16 });
        } else if (points.length === 1) {
          dualMap.setView(points[0], 15);
        }

        setTimeout(function() { dualMap.invalidateSize(); }, 120);
      }
    })();
  </script>
</body>
</html>
''';
  }

  String _buildGoogleMapsHtml(String apiKey) {
    final escapedConfig = jsonEncode(_buildConfigMap()).replaceAll('</', '<\\/');
    final encodedKey = Uri.encodeQueryComponent(apiKey);

    return '''
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>IQ POS Map</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; }
    html, body { width: 100%; height: 100%; overflow: hidden; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; background: #f8fafc; }
    #map { width: 100%; height: 100%; }
    .search-bar {
      position: absolute;
      top: 12px;
      left: 12px;
      right: 60px;
      max-width: 460px;
      z-index: 10;
      display: flex;
      gap: 6px;
      background: #ffffff;
      padding: 6px;
      border-radius: 10px;
      box-shadow: 0 4px 14px rgba(15, 23, 42, 0.16);
      border: 1px solid #e2e8f0;
    }
    .search-bar input {
      flex: 1;
      border: none;
      outline: none;
      font-size: 13px;
      padding: 6px 8px;
      color: #0f172a;
      background: transparent;
    }
    .search-bar button {
      border: none;
      background: #16a34a;
      color: #ffffff;
      font-size: 12.5px;
      font-weight: 700;
      padding: 6px 12px;
      border-radius: 7px;
      cursor: pointer;
    }
    .search-bar button:hover { background: #15803d; }
    .coord-pill {
      position: absolute;
      bottom: 14px;
      left: 12px;
      z-index: 10;
      background: rgba(15, 23, 42, 0.88);
      color: #ffffff;
      padding: 7px 12px;
      border-radius: 8px;
      font-size: 12px;
      font-weight: 600;
      box-shadow: 0 2px 10px rgba(0, 0, 0, 0.2);
    }
    .legend {
      position: absolute;
      top: 12px;
      left: 12px;
      z-index: 10;
      display: flex;
      gap: 12px;
      align-items: center;
      background: rgba(255, 255, 255, 0.96);
      padding: 8px 12px;
      border-radius: 10px;
      border: 1px solid #e2e8f0;
      box-shadow: 0 3px 12px rgba(15, 23, 42, 0.12);
      font-size: 12px;
      font-weight: 700;
      color: #0f172a;
    }
    .legend-item { display: flex; align-items: center; gap: 6px; }
    .dot { width: 10px; height: 10px; border-radius: 50%; display: inline-block; }
    .dot-rest { background: #16a34a; }
    .dot-cust { background: #dc2626; }
    .map-err {
      display: flex;
      align-items: center;
      justify-content: center;
      height: 100%;
      padding: 24px;
      text-align: center;
      color: #991b1b;
      background: #fef2f2;
      font-size: 13px;
      font-weight: 600;
    }
  </style>
</head>
<body>
  <div id="picker-ui" class="search-bar" style="display:none;">
    <input id="search-input" type="text" placeholder="Search restaurant address or landmark..." />
    <button id="search-btn" type="button">Search</button>
  </div>
  <div id="dual-legend" class="legend" style="display:none;"></div>
  <div id="coord-pill" class="coord-pill" style="display:none;">Click on the map or search to set pin</div>
  <div id="map"></div>

  <script>
    var CFG = $escapedConfig;

    function notifyHost(payload) {
      try {
        if (window.chrome && window.chrome.webview && window.chrome.webview.postMessage) {
          window.chrome.webview.postMessage(payload);
        } else if (window.IqPosMapChannel && window.IqPosMapChannel.postMessage) {
          window.IqPosMapChannel.postMessage(JSON.stringify(payload));
        }
      } catch (e) {}
    }

    function escapeHtml(str) {
      return String(str || '')
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;');
    }

    window.gm_authFailure = function() {
      var msg = 'Google Maps authentication failed. Please verify GOOGLE_MAPS_API_KEY.';
      document.getElementById('map').innerHTML = '<div class="map-err">' + msg + '</div>';
      notifyHost({ type: 'map_error', message: msg });
    };

    window.initMap = function() {
      var mapEl = document.getElementById('map');

      if (CFG.mode === 'picker') {
        document.getElementById('picker-ui').style.display = 'flex';
        var pill = document.getElementById('coord-pill');
        pill.style.display = 'block';

        var hasInit = typeof CFG.initialLat === 'number' && typeof CFG.initialLng === 'number';
        var startCenter = hasInit
          ? { lat: CFG.initialLat, lng: CFG.initialLng }
          : { lat: 20.5937, lng: 78.9629 };

        var map = new google.maps.Map(mapEl, {
          center: startCenter,
          zoom: hasInit ? 16 : 4,
          streetViewControl: false,
          fullscreenControl: false,
          mapTypeControl: true,
        });

        var marker = null;

        function setMarker(lat, lng, shouldPan) {
          var pos = { lat: Number(lat.toFixed(7)), lng: Number(lng.toFixed(7)) };
          if (!marker) {
            marker = new google.maps.Marker({
              position: pos,
              map: map,
              draggable: true,
              title: 'Selected Restaurant Location',
            });
            marker.addListener('dragend', function(ev) {
              if (!ev || !ev.latLng) return;
              updateSelected(ev.latLng.lat(), ev.latLng.lng());
            });
          } else {
            marker.setPosition(pos);
          }
          if (shouldPan) {
            map.panTo(pos);
            if (map.getZoom() < 15) map.setZoom(16);
          }
          updateSelected(pos.lat, pos.lng);
        }

        function updateSelected(lat, lng) {
          var cleanLat = Number(Number(lat).toFixed(7));
          var cleanLng = Number(Number(lng).toFixed(7));
          pill.textContent = 'Selected: ' + cleanLat.toFixed(6) + ', ' + cleanLng.toFixed(6) + ' (drag marker to fine-tune)';
          notifyHost({ type: 'location_picked', latitude: cleanLat, longitude: cleanLng });
        }

        if (hasInit) {
          setMarker(CFG.initialLat, CFG.initialLng, false);
        }

        map.addListener('click', function(ev) {
          if (!ev || !ev.latLng) return;
          setMarker(ev.latLng.lat(), ev.latLng.lng(), false);
        });

        var input = document.getElementById('search-input');
        var searchBtn = document.getElementById('search-btn');
        var geocoder = new google.maps.Geocoder();

        if (google.maps.places && google.maps.places.Autocomplete) {
          var autocomplete = new google.maps.places.Autocomplete(input);
          autocomplete.bindTo('bounds', map);
          autocomplete.addListener('place_changed', function() {
            var place = autocomplete.getPlace();
            if (place && place.geometry && place.geometry.location) {
              setMarker(place.geometry.location.lat(), place.geometry.location.lng(), true);
            }
          });
        }

        function runGeocodeSearch() {
          var q = (input.value || '').trim();
          if (!q) return;
          geocoder.geocode({ address: q }, function(results, status) {
            if (status === 'OK' && results && results[0] && results[0].geometry && results[0].geometry.location) {
              var loc = results[0].geometry.location;
              setMarker(loc.lat(), loc.lng(), true);
            }
          });
        }

        searchBtn.addEventListener('click', runGeocodeSearch);
        input.addEventListener('keydown', function(e) {
          if (e.key === 'Enter') {
            e.preventDefault();
            runGeocodeSearch();
          }
        });
      } else {
        var hasRest = typeof CFG.restaurantLat === 'number' && typeof CFG.restaurantLng === 'number';
        var hasCust = typeof CFG.customerLat === 'number' && typeof CFG.customerLng === 'number';
        var legend = document.getElementById('dual-legend');
        var legendHtml = '';
        if (hasRest) legendHtml += '<div class="legend-item"><span class="dot dot-rest"></span><span>Restaurant</span></div>';
        if (hasCust) legendHtml += '<div class="legend-item"><span class="dot dot-cust"></span><span>Customer</span></div>';
        if (legendHtml) {
          legend.innerHTML = legendHtml;
          legend.style.display = 'flex';
        }

        var fallbackCenter = hasRest
          ? { lat: CFG.restaurantLat, lng: CFG.restaurantLng }
          : (hasCust ? { lat: CFG.customerLat, lng: CFG.customerLng } : { lat: 20.5937, lng: 78.9629 });

        var dualMap = new google.maps.Map(mapEl, {
          center: fallbackCenter,
          zoom: 15,
          streetViewControl: false,
          fullscreenControl: false,
          mapTypeControl: true,
        });

        var bounds = new google.maps.LatLngBounds();
        var count = 0;

        if (hasRest) {
          var restPos = { lat: CFG.restaurantLat, lng: CFG.restaurantLng };
          var restMarker = new google.maps.Marker({
            position: restPos,
            map: dualMap,
            title: CFG.restaurantTitle || 'Restaurant Location',
            label: { text: 'R', color: '#ffffff', fontWeight: 'bold' },
            icon: {
              path: google.maps.SymbolPath.CIRCLE,
              scale: 13,
              fillColor: '#16a34a',
              fillOpacity: 1,
              strokeColor: '#ffffff',
              strokeWeight: 2.5,
            },
          });
          var restInfo = new google.maps.InfoWindow({
            content: '<div style="font-size:12px;font-weight:700;color:#065f46;">Restaurant</div><div style="font-size:12px;">' + escapeHtml(CFG.restaurantTitle) + '</div>'
          });
          restMarker.addListener('click', function() { restInfo.open(dualMap, restMarker); });
          bounds.extend(restPos);
          count++;
        }

        if (hasCust) {
          var custPos = { lat: CFG.customerLat, lng: CFG.customerLng };
          var custMarker = new google.maps.Marker({
            position: custPos,
            map: dualMap,
            title: CFG.customerTitle || 'Customer Delivery Location',
            label: { text: 'C', color: '#ffffff', fontWeight: 'bold' },
            icon: {
              path: google.maps.SymbolPath.CIRCLE,
              scale: 13,
              fillColor: '#dc2626',
              fillOpacity: 1,
              strokeColor: '#ffffff',
              strokeWeight: 2.5,
            },
          });
          var custInfo = new google.maps.InfoWindow({
            content: '<div style="font-size:12px;font-weight:700;color:#991b1b;">Customer</div><div style="font-size:12px;">' + escapeHtml(CFG.customerTitle) + '</div>'
          });
          custMarker.addListener('click', function() { custInfo.open(dualMap, custMarker); });
          bounds.extend(custPos);
          count++;
        }

        if (count >= 2) {
          dualMap.fitBounds(bounds, { top: 64, right: 48, bottom: 48, left: 48 });
          google.maps.event.addListenerOnce(dualMap, 'bounds_changed', function() {
            if (dualMap.getZoom() > 16) dualMap.setZoom(16);
          });
        } else if (count === 1) {
          dualMap.setCenter(fallbackCenter);
          dualMap.setZoom(15);
        }
      }
    };
  </script>
  <script async defer src="https://maps.googleapis.com/maps/api/js?key=$encodedKey&libraries=places&callback=initMap"></script>
</body>
</html>
''';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Container(
        color: const Color(0xFFF8FAFC),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: AppConstants.posGreenDark),
            const SizedBox(height: 12),
            Text(
              'Loading Map...',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextMedium,
              ),
            ),
          ],
        ),
      );
    }

    if (_error != null) {
      return Container(
        color: const Color(0xFFFEF2F2),
        padding: const EdgeInsets.all(24),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 40, color: AppConstants.posRed),
            const SizedBox(height: 10),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF991B1B),
              ),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: _initMap,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('Retry Map'),
            ),
          ],
        ),
      );
    }

    if (_isWindows && _winController != null && _winReady) {
      return ww.Webview(_winController!);
    }

    if (!_isWindows && _mobileController != null) {
      return wf.WebViewWidget(controller: _mobileController!);
    }

    return const SizedBox.shrink();
  }
}
