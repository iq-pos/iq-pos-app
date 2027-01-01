import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_constants.dart';
import '../data/printer_sqlite.dart';
import '../models/printer_group_model.dart';
import '../models/printer_settings_model.dart';
import '../models/receipt_model.dart';
import '../models/receipt_routing_model.dart';
import '../printing/android_bluetooth_printer.dart';
import '../printing/android_usb_printer.dart';
import '../printing/bluetooth_printer.dart';
import '../printing/esc_pos.dart';
import '../printing/inbuilt_printer.dart';
import '../printing/label_printer_commands.dart';
import '../printing/logo_label_commands.dart';
import '../printing/lan_printer.dart';
import '../printing/printer_job_queue.dart';
import '../printing/usb_printer.dart';
import '../printing/wifi_printer.dart';
import '../state/product_catalog.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'business_module_service.dart';
import 'label_logo_service.dart';
import 'location_service.dart';
import 'settings_service.dart';
import 'upload_service.dart';

// ══════════════════════════════════════════════════════
//  PRINTER SERVICE
//
//  Dart port of `electron/ipc/printers.js`. The SQLite `printer_settings`
//  table is replaced by a JSON list in SharedPreferences; every handler keeps
//  the same name, argument order, validation rules and return shape.
// ══════════════════════════════════════════════════════

class PrinterService {
  PrinterService._();
  static final PrinterService instance = PrinterService._();

  /// Incremented whenever printer configurations change locally or via sync.
  final ValueNotifier<int> printersRevision = ValueNotifier<int>(0);

  static const String _prefsKey = 'printer_settings';
  static const String _prefsNextIdKey = 'printer_settings_next_id';

  /// Where the old one-printer-per-document routing table lives. Read once by
  /// [_ensureMigrated], never written.
  static const String _prefsRoutingKey = 'receipt_routing';

  /// Set once the routing table has been folded into per-printer flags, so the
  /// migration cannot run a second time and overwrite a deliberate change.
  static const String _prefsMigratedKey = 'printer_receipt_flags_migrated';

  /// Fetches uploaded logos. Overridable for tests; defaults to a plain client.
  http.Client client = http.Client();

  Directory? _logosDir;

  // ── PRINTER GROUPS ───────────────────────────────────────────

  List<PrinterGroupModel> _cachedPrinterGroups = const [];
  List<PrinterGroupModel> get cachedPrinterGroups => _cachedPrinterGroups;

  @visibleForTesting
  void resetPrinterGroupsCache() {
    _cachedPrinterGroups = const [];
  }

  /// Tracks printed individual-label quantities per order key in memory so
  /// completing a Quick Sale / Dine-In order (which fires both kitchen and
  /// customer receipt pipelines) does not duplicate 30 × 50 mm labels.
  final Map<String, Map<String, int>> _printedOrderLabelCounts = {};

  /// Clears label deduplication memory for one order (e.g. intentional manual
  /// reprint from Sales History) or clears all when [orderNumber] is null.
  void clearOrderLabelHistory([String? orderNumber]) {
    if (orderNumber == null) {
      _printedOrderLabelCounts.clear();
      return;
    }
    final key = orderNumber.trim().toLowerCase();
    if (key.isNotEmpty) {
      _printedOrderLabelCounts.remove(key);
    }
  }

  /// Clears runtime caches when ending or switching a POS user session.
  void clearSessionCache() {
    _cachedPrinterGroups = const [];
    _migration = null;
    _printedOrderLabelCounts.clear();
  }

  /// Clears branch-scoped printer settings, routing, and printer group caches
  /// when switching to another operational location on the same device.
  Future<void> clearBranchPrinterCaches() async {
    clearSessionCache();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKey);
      await prefs.remove(_prefsNextIdKey);
      await prefs.remove(_prefsRoutingKey);
      await prefs.remove(_prefsMigratedKey);
      await prefs.remove('cached_printer_groups');
    } catch (_) {}
    printersRevision.value++;
  }

  /// Fetches printer groups from `/api/printer-groups`.
  /// Persists in SharedPreferences for offline resilience and refreshes any
  /// locally saved USB/LAN printers linked to those groups.
  Future<List<PrinterGroupModel>> fetchPrinterGroups({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedPrinterGroups.isNotEmpty) {
      return _cachedPrinterGroups;
    }
    if (!AppModeController.instance.isOfflineMode) {
      try {
      String? businessId;
      try {
        final user = await AuthService.instance.getStoredUser();
        if (user != null && user.businessId.isNotEmpty) {
          businessId = user.businessId;
        }
      } catch (_) {}

      final locId = LocationService.instance.currentLocationId;
      final baseUri = Uri.parse('${AppConstants.baseUrl}/api/printer-groups');
      final qParams = <String, String>{
        if (businessId != null && businessId.isNotEmpty) 'business_id': businessId,
        if (locId != null && locId > 0) 'location_id': '$locId',
      };
      final uri = qParams.isNotEmpty
          ? baseUri.replace(queryParameters: qParams)
          : baseUri;
      final headers = await _authHeaders(json: true);
      final res = await client.get(uri, headers: headers).timeout(const Duration(seconds: 10));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = jsonDecode(res.body);
        final dynamic rawList = body is Map
            ? (body['printer_groups'] ?? body['groups'])
            : (body is List ? body : null);
        final list = rawList is List ? rawList : const [];
        final groups = list
            .whereType<Map>()
            .map((e) => PrinterGroupModel.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        _cachedPrinterGroups = groups;
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(
            'cached_printer_groups',
            jsonEncode(groups.map((g) => g.toJson()).toList()),
          );
        } catch (_) {}
        await _refreshLocalPrintersFromGroups(groups);
        return groups;
      }
      } catch (e) {
        debugPrint('PrinterService.fetchPrinterGroups warning: $e');
      }
    }

    if (_cachedPrinterGroups.isEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString('cached_printer_groups');
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw) as List;
          _cachedPrinterGroups = decoded
              .whereType<Map>()
              .map((e) => PrinterGroupModel.fromJson(Map<String, dynamic>.from(e)))
              .toList();
        }
      } catch (_) {}
    }
    return _cachedPrinterGroups;
  }

  List<PrinterGroupModel> _hydrateGroupsList(
    PrinterSettings printer,
    Map<int, PrinterGroupModel> groupMap,
  ) {
    final existing = printer.effectivePrinterGroups;
    if (existing.isEmpty) return const [];
    final out = <PrinterGroupModel>[];
    final seen = <int>{};
    for (final g in existing) {
      if (g.id <= 0 || !seen.add(g.id)) continue;
      out.add(groupMap[g.id] ?? g);
    }
    return out;
  }

  bool _groupsListsEqual(List<PrinterGroupModel> a, List<PrinterGroupModel> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].name != b[i].name ||
          a[i].assignmentType != b[i].assignmentType ||
          !listEquals(a[i].categoryIds, b[i].categoryIds) ||
          !listEquals(a[i].productIds, b[i].productIds) ||
          !listEquals(a[i].categoryNames, b[i].categoryNames) ||
          !listEquals(a[i].productNames, b[i].productNames)) {
        return false;
      }
    }
    return true;
  }

  /// Keeps locally stored USB & LAN printers in SharedPreferences synchronized
  /// with any updated Printer Group definitions fetched from the Admin Panel.
  Future<void> _refreshLocalPrintersFromGroups(List<PrinterGroupModel> groups) async {
    if (groups.isEmpty) return;
    try {
      final groupMap = <int, PrinterGroupModel>{
        for (final g in groups) g.id: g,
      };
      final printers = await _readAll();
      var changed = false;
      for (var i = 0; i < printers.length; i++) {
        final p = printers[i];
        final current = p.effectivePrinterGroups;
        if (current.isEmpty) continue;
        final updatedGroups = _hydrateGroupsList(p, groupMap);
        if (!_groupsListsEqual(current, updatedGroups) ||
            (p.printerGroups.isEmpty && updatedGroups.isNotEmpty)) {
          printers[i] = p.copyWith(printerGroups: updatedGroups);
          changed = true;
        }
      }
      if (changed) {
        await _writeAll(printers);
      }
    } catch (e) {
      debugPrint('PrinterService._refreshLocalPrintersFromGroups warning: $e');
    }
  }

  /// Ensures a printer has the latest group routing rules before printing
  /// (works consistently for both USB and LAN printers).
  PrinterSettings _resolvePrinterWithGroup(PrinterSettings printer) {
    final current = printer.effectivePrinterGroups;
    if (current.isEmpty || _cachedPrinterGroups.isEmpty) {
      return printer;
    }
    final groupMap = <int, PrinterGroupModel>{
      for (final g in _cachedPrinterGroups) g.id: g,
    };
    return printer.copyWith(printerGroups: _hydrateGroupsList(printer, groupMap));
  }

  // ── STORE LOGO FILE HELPERS ───────────────────────────────────

  /// Returns the directory used to store store logos, creating it on demand.
  ///
  /// Only the path is cached, never the fact that it exists: app storage can be
  /// cleared underneath a running app, and a cache that skipped the check would
  /// hand back a directory that is gone — so the next logo save would fail with
  /// the same "no such file or directory" it is meant to prevent.
  Future<Directory> getStoreLogosDir() async {
    var dir = _logosDir;
    if (dir == null) {
      final base = await getApplicationSupportDirectory();
      dir = Directory('${base.path}${Platform.pathSeparator}store-logos');
      _logosDir = dir;
    }
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Brings a picked logo into the app's store-logos directory so it can be
  /// reloaded on later launches. Returns the stable filename inside that
  /// directory, or the filename unchanged if the file is already there.
  ///
  /// [src] is whatever [pickLogo] handed back, which is not always a local
  /// path: only Windows drives a native file dialog, and every other platform
  /// — Android included — uploads the image and gets a backend URL. Copying a
  /// URL with `File.copy` is what produced
  /// `PathNotFoundException … path = 'http://…/uploads/product-….png'`, so a
  /// remote source is downloaded rather than copied.
  ///
  /// Falls back to returning the URL itself when the download fails: the logo
  /// still renders (both [readLogoBytes] and the ESC/POS rasteriser fetch
  /// remote logos), it just costs a request each time instead of being local.
  Future<String?> copyLogoToAppDir(String? src) async {
    if (src == null || src.isEmpty) return null;

    // Web has no filesystem to copy into, and readLogoBytes fetches remote
    // logos directly — so the URL is already the storable form there.
    if (kIsWeb) return src;

    final logosDir = await getStoreLogosDir();

    if (_isRemote(src)) {
      final bytes = await _fetchBytes(src);
      if (bytes == null || bytes.isEmpty) return src;
      final name = _newLogoName(Uri.tryParse(src)?.path ?? src);
      final dest = '${logosDir.path}${Platform.pathSeparator}$name';
      await File(dest).writeAsBytes(bytes, flush: true);
      return name;
    }

    // If already in our dir, just return the filename
    final normalisedSrc = File(src).absolute.path;
    if (normalisedSrc.startsWith(logosDir.absolute.path)) {
      return _basename(normalisedSrc);
    }

    final name = _newLogoName(src);
    final dest = '${logosDir.path}${Platform.pathSeparator}$name';
    await File(src).copy(dest);
    return name; // relative filename inside store-logos
  }

  /// Normalises the form's logo value into what gets persisted on the printer.
  ///
  /// The form can hand back four things — null (logo removed), a filename
  /// already inside store-logos (edit with the logo untouched), an absolute
  /// path (Windows file dialog) or a backend URL (every other platform). Only
  /// the last two need bringing local, and running the first two through
  /// [copyLogoToAppDir] is what made `create` throw where `update` did not.
  Future<String?> _resolveLogoForSave(String? storeLogo) async {
    if (storeLogo == null || storeLogo.trim().isEmpty) return null;
    final value = storeLogo.trim();

    if (!kIsWeb && !_isRemote(value) && !_isAbsolute(value)) {
      return value; // already a store-logos filename
    }
    return copyLogoToAppDir(value);
  }

  static String _newLogoName(String source) {
    final ext = _extension(source).isNotEmpty ? _extension(source) : '.png';
    return 'logo-${DateTime.now().millisecondsSinceEpoch}$ext';
  }

  /// GETs [url] and returns its bytes, or null when it cannot be fetched.
  Future<Uint8List?> _fetchBytes(String url) async {
    try {
      final response = await client
          .get(Uri.parse(url), headers: AppConstants.apiHeaders)
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      return response.bodyBytes;
    } catch (_) {
      return null;
    }
  }

  /// Reads the raw bytes of a logo from an absolute path or a store-logos
  /// filename. Equivalent to the JS `fileToDataUri` helper — the bytes feed
  /// both the ESC/POS rasteriser and the on-screen preview.
  Future<Uint8List?> readLogoBytes(String? filePath) async {
    if (filePath == null || filePath.isEmpty) return null;

    // An uploaded logo is stored as the URL the backend serves it from, which
    // is the only form the web build can produce — and the only one it can
    // read back, since there is no local filesystem there.
    if (_isRemote(filePath)) return _fetchBytes(filePath);

    // Web has no filesystem, so a stored path can only be a leftover from a
    // desktop install; reading it would throw rather than return null.
    if (kIsWeb) return null;

    try {
      final resolved = _isAbsolute(filePath)
          ? filePath
          : '${(await getStoreLogosDir()).path}${Platform.pathSeparator}$filePath';
      final file = File(resolved);
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  static bool _isRemote(String value) =>
      value.startsWith('http://') || value.startsWith('https://');

  // ── SYSTEM PRINTER DISCOVERY ──────────────────────────────────

  /// `printers:getSystemPrinters` — every USB printer this device can print to.
  ///
  /// Windows answers from the spooler's installed-printer list. Android has no
  /// spooler, so the USB bus is enumerated directly — a printer on the end of
  /// an OTG cable is detected with no driver to install and nothing to set up
  /// first. Any other platform has neither and returns nothing, which shows the
  /// form's "no printers detected" note rather than an empty dropdown.
  Future<List<SystemPrinter>> getSystemPrinters() async {
    if (kIsWeb) return [];

    if (Platform.isAndroid) {
      final devices = await listAndroidUsbPrinters();
      return devices
          .map((d) => SystemPrinter(
                // The vendor:product key is what gets saved, so the printer
                // still resolves after a replug reassigns its device id.
                name: d.deviceKey,
                displayName: d.displayName,
              ))
          .toList();
    }

    if (!Platform.isWindows) return [];
    try {
      final result = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          'Get-CimInstance -ClassName Win32_Printer | '
              'Select-Object Name, DriverName | ConvertTo-Json -Compress',
        ],
        runInShell: false,
      );
      if (result.exitCode != 0) return [];

      final out = (result.stdout ?? '').toString().trim();
      if (out.isEmpty) return [];

      final decoded = jsonDecode(out);
      final rows = decoded is List ? decoded : [decoded];
      final printers = <SystemPrinter>[];
      for (final row in rows) {
        if (row is! Map) continue;
        final name = row['Name'] as String?;
        if (name == null || name.isEmpty) continue;
        printers.add(SystemPrinter(name: name, displayName: name));
      }
      return printers;
    } catch (_) {
      return [];
    }
  }

  /// Opens an image picker and returns a reference to the chosen logo, or null
  /// when the user cancelled.
  ///
  /// On Windows the native dialog is used and the absolute path is returned, so
  /// existing installs keep behaving exactly as before. Everywhere else — the
  /// web build in particular — the file is uploaded to the backend and its URL
  /// is returned instead. Both forms are accepted by [readLogoBytes].
  ///
  /// The old implementation opened with `Platform.isWindows`, which throws
  /// UnsupportedError on web rather than returning false, so pressing "Upload
  /// logo" in a browser failed before it did anything.
  Future<String?> pickLogo() async {
    if (kIsWeb || !Platform.isWindows) return _pickAndUploadLogo();

    final stamp = DateTime.now().millisecondsSinceEpoch;
    final scriptPath =
        '${Directory.systemTemp.path}${Platform.pathSeparator}pick-logo-$stamp.ps1';
    const script = r'''
Add-Type -AssemblyName System.Windows.Forms
$dialog = New-Object System.Windows.Forms.OpenFileDialog
$dialog.Title = "Select Store Logo"
$dialog.Filter = "Images|*.png;*.jpg;*.jpeg;*.gif;*.webp;*.bmp"
$dialog.Multiselect = $false
if ($dialog.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) {
  [Console]::Out.Write($dialog.FileName)
}
''';

    try {
      await File(scriptPath).writeAsString(script, flush: true);
      final result = await Process.run(
        'powershell.exe',
        ['-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', scriptPath],
        runInShell: false,
      );
      final picked = (result.stdout ?? '').toString().trim();
      if (picked.isEmpty) return null;
      return picked; // absolute path — will be copied on save
    } catch (_) {
      return null;
    } finally {
      try {
        await File(scriptPath).delete();
      } catch (_) {}
    }
  }

  /// Picks an image and stores it on the backend, returning the served URL.
  ///
  /// Used wherever there is no native file dialog to drive — the browser most
  /// of all, which has no filesystem path to hand back in the first place.
  Future<String?> _pickAndUploadLogo() async {
    final result = await UploadService.instance.pickAndUploadImage();
    if (result.cancelled) return null;
    if (!result.isSuccess) {
      // Surfaced by the caller as "no logo chosen"; the reason is logged so a
      // failed upload is not silently indistinguishable from a cancel.
      debugPrint('Logo upload failed: ${result.error}');
      return null;
    }
    return result.imageUrl;
  }

  // ── PERSISTENCE (SQLite for LAN printers, SharedPreferences for USB) ──────

  Future<List<PrinterSettings>> _readAll() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefsKey);
    List<PrinterSettings> printers = [];
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as List<dynamic>;
        printers = decoded
            .map((e) => PrinterSettings.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {
        printers = [];
      }
    }

    // For LAN printers: retrieve report-printing configuration independently from SQLite
    for (var i = 0; i < printers.length; i++) {
      if (printers[i].connectionType == 'lan') {
        final sqliteReports = await PrinterSqlite.instance.getLanPrintReports(printers[i].id);
        if (sqliteReports != null) {
          printers[i] = printers[i].copyWith(printReports: sqliteReports == 1);
        }
      } else if (printers[i].connectionType == 'wifi') {
        final sqliteReports = await PrinterSqlite.instance.getWifiPrintReports(printers[i].id);
        if (sqliteReports != null) {
          printers[i] = printers[i].copyWith(printReports: sqliteReports == 1);
        }
      }
    }

    return printers;
  }

  Future<void> _writeAll(List<PrinterSettings> printers) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _prefsKey,
      jsonEncode(printers.map((p) => p.toJson()).toList()),
    );

    // Save LAN & Wi-Fi printers into SQLite printers table (USB & Bluetooth stay in SharedPreferences only)
    for (final p in printers) {
      if (p.connectionType == 'lan') {
        await PrinterSqlite.instance.saveLanPrinter(p);
      } else if (p.connectionType == 'wifi') {
        await PrinterSqlite.instance.saveWifiPrinter(p);
      }
    }
    printersRevision.value++;
  }

  Future<int> _nextId() async {
    final prefs = await SharedPreferences.getInstance();
    final next = (prefs.getInt(_prefsNextIdKey) ?? 0) + 1;
    await prefs.setInt(_prefsNextIdKey, next);
    return next;
  }

  // ── LAN PRINTER SERVER SYNC & PERSISTENCE ────────────────────

  Future<Map<String, String>> _authHeaders({bool json = false}) async {
    return await AuthService.instance.getAuthHeaders(isJson: json);
  }

  Future<void> _syncLanPrinterToServer(PrinterSettings printer) async {
    try {
      final user = await AuthService.instance.getStoredUser();
      final businessId = user?.businessId;
      final locId = LocationService.instance.currentLocationId;
      final payload = printer.toJson();
      if (businessId != null && businessId.isNotEmpty) {
        payload['business_id'] = businessId;
      }
      if (locId != null && locId > 0) {
        payload['location_id'] = locId;
      }

      final uri = Uri.parse('${AppConstants.baseUrl}${AppConstants.printersEndpoint}');
      final headers = await _authHeaders(json: true);
      final res = await client
          .post(uri, headers: headers, body: jsonEncode(payload))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final body = jsonDecode(res.body) as Map<String, dynamic>;
        if (body['success'] == true && body['printer'] is Map) {
          final savedMap = Map<String, dynamic>.from(body['printer'] as Map);
          final serverId = AppConstants.parseInt(savedMap['id']);
          if (serverId > 0 && serverId != printer.id) {
            final all = await _readAll();
            final idx = all.indexWhere((p) =>
                p.id == printer.id ||
                (p.connectionType == 'lan' &&
                    p.ipAddress == printer.ipAddress &&
                    p.port == printer.port));
            if (idx >= 0) {
              all[idx] = all[idx].copyWith(id: serverId);
              await _writeAll(all);
            }
          }
        }
      }
    } catch (e) {
      debugPrint('PrinterService: _syncLanPrinterToServer warning: $e');
    }
  }

  Future<void> _updateLanPrinterOnServer(PrinterSettings printer) async {
    try {
      final user = await AuthService.instance.getStoredUser();
      final businessId = user?.businessId;
      final locId = LocationService.instance.currentLocationId;
      final payload = printer.toJson();
      if (businessId != null && businessId.isNotEmpty) {
        payload['business_id'] = businessId;
      }
      if (locId != null && locId > 0) {
        payload['location_id'] = locId;
      }

      final uri = printer.id > 0
          ? Uri.parse('${AppConstants.baseUrl}${AppConstants.printersEndpoint}/${printer.id}')
          : Uri.parse('${AppConstants.baseUrl}${AppConstants.printersEndpoint}');
      final headers = await _authHeaders(json: true);
      if (printer.id > 0) {
        await client
            .put(uri, headers: headers, body: jsonEncode(payload))
            .timeout(const Duration(seconds: 10));
      } else {
        await client
            .post(uri, headers: headers, body: jsonEncode(payload))
            .timeout(const Duration(seconds: 10));
      }
    } catch (e) {
      debugPrint('PrinterService: _updateLanPrinterOnServer warning: $e');
    }
  }

  Future<void> _deleteLanPrinterOnServer(int id) async {
    if (id <= 0) return;
    try {
      final uri = Uri.parse('${AppConstants.baseUrl}${AppConstants.printersEndpoint}/$id');
      final headers = await _authHeaders(json: true);
      await client
          .delete(uri, headers: headers)
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint('PrinterService: _deleteLanPrinterOnServer warning: $e');
    }
  }

  /// Merges server LAN printers into local storage while preserving all local USB printers.
  Future<void> applyServerLanPrinters(List<dynamic> serverPrinters) async {
    final currentPrinters = await _readAll();
    final localOnlyPrinters = currentPrinters
        .where((p) => p.connectionType != 'lan' && p.connectionType != 'wifi')
        .toList();

    int maxId = 0;
    for (final p in localOnlyPrinters) {
      if (p.id > maxId) maxId = p.id;
    }

    final newNetworkPrinters = <PrinterSettings>[];
    for (final raw in serverPrinters) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final connType = (map['connection_type'] ?? 'lan').toString().trim().toLowerCase();
      if (connType != 'lan' && connType != 'wifi') continue;

      int id = AppConstants.parseInt(map['id']);
      if (id <= 0) {
        maxId++;
        id = maxId;
      } else {
        if (id > maxId) maxId = id;
      }

      final sqliteReports = connType == 'wifi'
          ? await PrinterSqlite.instance.getWifiPrintReports(id)
          : await PrinterSqlite.instance.getLanPrintReports(id);

      final parsed = PrinterSettings.fromJson({
        ...map,
        'id': id,
        'printer_name': (map['printer_name'] as String? ?? '').trim(),
        'connection_type': connType,
        'ip_address': (map['ip_address'] as String? ?? '').trim(),
        'port': map['port'] != null ? AppConstants.parseInt(map['port']) : 9100,
        'print_reports': sqliteReports == 1 ||
            (map['print_reports'] == 1 ||
                map['print_reports'] == true ||
                map['print_reports'] == '1'),
      });
      newNetworkPrinters.add(_resolvePrinterWithGroup(parsed));
    }

    final combined = [...localOnlyPrinters, ...newNetworkPrinters];
    await _writeAll(combined);

    final prefs = await SharedPreferences.getInstance();
    final currentNext = prefs.getInt(_prefsNextIdKey) ?? 0;
    if (maxId >= currentNext) {
      await prefs.setInt(_prefsNextIdKey, maxId + 1);
    }
  }

  /// Uploads all local LAN printers to `/api/printers/sync`, merges with server,
  /// refreshes Printer Groups for all USB & LAN printers, and updates local storage.
  Future<PrintResult> syncLanPrintersWithServer() async {
    try {
      await fetchPrinterGroups(forceRefresh: true);
      final currentPrinters = await _readAll();
      final lanPrinters = currentPrinters
          .where((p) => p.connectionType == 'lan' || p.connectionType == 'wifi')
          .toList();

      final user = await AuthService.instance.getStoredUser();
      final businessId = user?.businessId;
      final locId = LocationService.instance.currentLocationId;

      final payload = {
        if (businessId != null && businessId.isNotEmpty) 'business_id': businessId,
        if (locId != null && locId > 0) 'location_id': locId,
        'printers': lanPrinters.map((p) => p.toJson()).toList(),
      };

      final uri =
          Uri.parse('${AppConstants.baseUrl}${AppConstants.syncPrintersEndpoint}');
      final headers = await _authHeaders(json: true);
      final response = await client
          .post(uri, headers: headers, body: jsonEncode(payload))
          .timeout(const Duration(seconds: 15));

      final body = ApiErrorHelper.fromHttpResponse(response);
      if (response.statusCode >= 200 &&
          response.statusCode < 300 &&
          body['success'] == true &&
          body['printers'] is List) {
        await applyServerLanPrinters(body['printers'] as List<dynamic>);
        return const PrintResult(success: true);
      }
      return PrintResult(
        success: false,
        error: body['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
      );
    } catch (e) {
      final errMap = ApiErrorHelper.fromException(e);
      return PrintResult(
        success: false,
        error: errMap['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
      );
    }
  }

  /// In-flight migration, so two concurrent reads cannot both decide it has
  /// not run yet and stamp the printers twice.
  Future<void>? _migration;

  Future<void> _migrateOnce() => _migration ??= _ensureMigrated();

  /// Forgets that the migration has run. Only for tests, which reseed
  /// SharedPreferences between cases and would otherwise inherit the first
  /// case's answer through this singleton.
  @visibleForTesting
  void resetMigrationCache() => _migration = null;

  /// `printers:list` — ORDER BY is_default DESC, printer_name.
  Future<List<PrinterSettings>> list() async {
    await _migrateOnce();
    final printers = await _readAll();
    printers.sort((a, b) {
      if (a.isDefault != b.isDefault) return a.isDefault ? -1 : 1;
      return a.printerName.compareTo(b.printerName);
    });
    return printers;
  }

  Future<PrinterSettings?> getById(int id) async {
    await _migrateOnce();
    for (final p in await _readAll()) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// `printers:getDefaultPrinterInfo` — the default printer, else the first
  /// enabled one, else the first one at all.
  Future<PrinterSettings?> getDefaultPrinterInfo() async {
    final printers = await _readAll();
    if (printers.isEmpty) return null;

    final byName = [...printers]
      ..sort((a, b) => a.printerName.compareTo(b.printerName));

    for (final p in byName) {
      if (p.isDefault) return p;
    }
    for (final p in byName) {
      if (p.isEnabled) return p;
    }
    return byName.first;
  }

  List<PrinterGroupModel> _normalizeAssignedGroups({
    List<PrinterGroupModel>? printerGroups,
    int? printerGroupId,
    String? printerGroupName,
    String? assignmentType,
    List<int>? categoryIds,
    List<int>? productIds,
    List<String>? categoryNames,
    List<String>? productNames,
  }) {
    if (printerGroups != null) {
      final seen = <int>{};
      final unique = <PrinterGroupModel>[];
      for (final g in printerGroups) {
        if (g.id > 0 && seen.add(g.id)) {
          unique.add(g);
        }
      }
      return unique;
    }
    if (printerGroupId != null && printerGroupId > 0) {
      return [
        PrinterGroupModel(
          id: printerGroupId,
          name: printerGroupName ?? '',
          assignmentType: assignmentType ?? 'Category',
          categoryIds: categoryIds ?? const [],
          productIds: productIds ?? const [],
          categoryNames: categoryNames ?? const [],
          productNames: productNames ?? const [],
        ),
      ];
    }
    return const [];
  }

  /// Finds an already-configured USB printer matching the same device key or name.
  ///
  /// Strictly scoped to `connectionType == 'usb'` — LAN printers are never checked.
  Future<PrinterSettings?> findDuplicateUsbPrinter({
    String? usbDeviceKey,
    required String printerName,
    int? excludeId,
  }) async {
    final printers = await _readAll();
    final candKey = (usbDeviceKey ?? printerName).trim().toLowerCase();
    final candName = printerName.trim().toLowerCase();

    for (final p in printers) {
      if (!p.isUsb) continue;
      if (excludeId != null && p.id == excludeId) continue;

      final existingKey = (p.usbDeviceKey ?? p.printerName).trim().toLowerCase();
      final existingName = p.printerName.trim().toLowerCase();

      if ((candKey.isNotEmpty &&
              (candKey == existingKey || candKey == existingName)) ||
          (candName.isNotEmpty &&
              (candName == existingKey || candName == existingName))) {
        return p;
      }
    }
    return null;
  }

  /// Returns paired Bluetooth devices on Android (with likely thermal printers sorted first).
  Future<({List<AndroidBluetoothPrinter> devices, String? error})>
      getBluetoothPrinters() async {
    if (kIsWeb || !Platform.isAndroid) {
      return (devices: const <AndroidBluetoothPrinter>[], error: null);
    }
    return listAndroidBluetoothPrinters();
  }

  /// Checks whether a Bluetooth printer with the same MAC address is already saved.
  Future<PrinterSettings?> findDuplicateBluetoothPrinter({
    required String? bluetoothAddress,
    int? excludeId,
  }) async {
    final addr = (bluetoothAddress ?? '').trim().toLowerCase();
    if (addr.isEmpty) return null;
    final existing = await _readAll();
    for (final p in existing) {
      if (excludeId != null && p.id == excludeId) continue;
      if (!p.isBluetooth) continue;
      if ((p.bluetoothAddress ?? '').trim().toLowerCase() == addr) {
        return p;
      }
    }
    return null;
  }

  /// `printers:create`
  Future<PrintResult> create({
    String? businessName,
    required String printerName,
    required String connectionType,
    String? bluetoothAddress,
    String? usbDeviceKey,
    String? ipAddress,
    int? port,
    String? paperSize,
    String? storeLogo,
    String? addrLine1,
    String? addrLine2,
    String? addrLine3,
    String? addrLine4,
    String? phoneNumber,
    bool? printReports,
    bool? labelPrinterToggle,
    String? labelProtocol,
    String? labelSize,
    int? labelWidthMm,
    int? labelHeightMm,
    List<PrinterGroupModel>? printerGroups,
    int? printerGroupId,
    String? printerGroupName,
    String? assignmentType,
    List<int>? categoryIds,
    List<int>? productIds,
    List<String>? categoryNames,
    List<String>? productNames,
  }) async {
    if (printerName.trim().isEmpty) {
      return const PrintResult(
          success: false, error: 'Printer name is required.');
    }
    final conn = connectionType.trim().toLowerCase();
    final isUsbConn = conn == 'usb';
    final isNetworkConn = conn == 'lan' || conn == 'wifi';
    final isBtConn = conn == 'bluetooth';
    if (isNetworkConn &&
        ((ipAddress == null || ipAddress.isEmpty) ||
            port == null ||
            port == 0)) {
      return PrintResult(
          success: false,
          error:
              'IP address and port are required for ${conn == 'wifi' ? 'Wi-Fi' : 'LAN'} printers.');
    }
    if (isBtConn && (bluetoothAddress == null || bluetoothAddress.trim().isEmpty)) {
      return const PrintResult(
        success: false,
        error: 'Please select a paired Bluetooth printer or enter its MAC address.',
      );
    }
    if (isBtConn) {
      final duplicate = await findDuplicateBluetoothPrinter(
        bluetoothAddress: bluetoothAddress,
      );
      if (duplicate != null) {
        return PrintResult(
          success: false,
          error:
              'Bluetooth printer "${duplicate.printerName}" is already added. Duplicate Bluetooth printers are not allowed.',
        );
      }
    }

    if (isUsbConn) {
      final duplicate = await findDuplicateUsbPrinter(
        usbDeviceKey: usbDeviceKey,
        printerName: printerName,
      );
      if (duplicate != null) {
        return PrintResult(
          success: false,
          error:
              'USB printer "${duplicate.printerName}" is already added. Duplicate USB printers are not allowed.',
        );
      }
    }

    try {
      // Bring the logo into the app data dir and store only the filename.
      final logoFilename = await _resolveLogoForSave(storeLogo);
      final assignedGroups = _normalizeAssignedGroups(
        printerGroups: printerGroups,
        printerGroupId: printerGroupId,
        printerGroupName: printerGroupName,
        assignmentType: assignmentType,
        categoryIds: categoryIds,
        productIds: productIds,
        categoryNames: categoryNames,
        productNames: productNames,
      );
      final primaryGroup =
          assignedGroups.isNotEmpty ? assignedGroups.first : null;
      final resolvedUsbLabelSize = isUsbConn
          ? UsbLabelSize.resolve(
              key: labelSize,
              widthMm: labelWidthMm,
              heightMm: labelHeightMm,
            )
          : UsbLabelSize.standard;

      final newPrinter = PrinterSettings(
        id: await _nextId(),
        businessName: businessName ?? '',
        printerName: printerName.trim(),
        connectionType: connectionType,
        bluetoothAddress: isBtConn ? bluetoothAddress?.trim() : null,
        usbDeviceKey: connectionType == 'usb' ? usbDeviceKey : null,
        ipAddress: isNetworkConn ? ipAddress : null,
        port: isNetworkConn ? port : null,
        paperSize: paperSize ?? PaperSize.mm80,
        storeLogoPath: logoFilename,
        addrLine1: addrLine1,
        addrLine2: addrLine2,
        addrLine3: addrLine3,
        addrLine4: addrLine4,
        phoneNumber: phoneNumber,
        isDefault: false,
        isEnabled: true,
        printReports: printReports ?? false,
        labelPrinterToggle:
            isUsbConn ? (labelPrinterToggle ?? true) : true,
        labelProtocol: isUsbConn
            ? UsbLabelProtocol.normalize(labelProtocol)
            : UsbLabelProtocol.tspl,
        labelSize: resolvedUsbLabelSize.key,
        labelWidthMm: resolvedUsbLabelSize.widthMm,
        labelHeightMm: resolvedUsbLabelSize.heightMm,
        printerGroups: assignedGroups,
        printerGroupId: primaryGroup?.id,
        printerGroupName: primaryGroup?.name,
        assignmentType: primaryGroup?.assignmentType,
        categoryIds: primaryGroup?.categoryIds ?? const [],
        productIds: primaryGroup?.productIds ?? const [],
        categoryNames: primaryGroup?.categoryNames ?? const [],
        productNames: primaryGroup?.productNames ?? const [],
      );
      final printers = await _readAll();
      printers.add(newPrinter);
      await _writeAll(printers);
      if (connectionType == 'lan' || connectionType == 'wifi') {
        _syncLanPrinterToServer(newPrinter);
      }
      return const PrintResult(success: true);
    } catch (err) {
      return PrintResult(success: false, error: err.toString());
    }
  }

  /// `printers:update`
  Future<PrintResult> update({
    required int id,
    String? businessName,
    required String printerName,
    required String connectionType,
    String? bluetoothAddress,
    String? usbDeviceKey,
    String? ipAddress,
    int? port,
    String? paperSize,
    String? storeLogo,
    String? addrLine1,
    String? addrLine2,
    String? addrLine3,
    String? addrLine4,
    String? phoneNumber,
    bool? printReports,
    bool? labelPrinterToggle,
    String? labelProtocol,
    String? labelSize,
    int? labelWidthMm,
    int? labelHeightMm,
    List<PrinterGroupModel>? printerGroups,
    int? printerGroupId,
    String? printerGroupName,
    String? assignmentType,
    List<int>? categoryIds,
    List<int>? productIds,
    List<String>? categoryNames,
    List<String>? productNames,
  }) async {
    if (printerName.trim().isEmpty) {
      return const PrintResult(
          success: false, error: 'Printer name is required.');
    }
    final conn = connectionType.trim().toLowerCase();
    final isUsbConn = conn == 'usb';
    final isNetworkConn = conn == 'lan' || conn == 'wifi';
    final isBtConn = conn == 'bluetooth';
    if (isNetworkConn &&
        ((ipAddress == null || ipAddress.isEmpty) ||
            port == null ||
            port == 0)) {
      return PrintResult(
          success: false,
          error:
              'IP address and port are required for ${conn == 'wifi' ? 'Wi-Fi' : 'LAN'} printers.');
    }
    if (isBtConn && (bluetoothAddress == null || bluetoothAddress.trim().isEmpty)) {
      return const PrintResult(
        success: false,
        error: 'Please select a paired Bluetooth printer or enter its MAC address.',
      );
    }
    if (isBtConn) {
      final duplicate = await findDuplicateBluetoothPrinter(
        bluetoothAddress: bluetoothAddress,
        excludeId: id,
      );
      if (duplicate != null) {
        return PrintResult(
          success: false,
          error:
              'Bluetooth printer "${duplicate.printerName}" is already added. Duplicate Bluetooth printers are not allowed.',
        );
      }
    }

    if (isUsbConn) {
      final duplicate = await findDuplicateUsbPrinter(
        usbDeviceKey: usbDeviceKey,
        printerName: printerName,
        excludeId: id,
      );
      if (duplicate != null) {
        return PrintResult(
          success: false,
          error:
              'USB printer "${duplicate.printerName}" is already added. Duplicate USB printers are not allowed.',
        );
      }
    }

    // Same four shapes as on create — null, a store-logos filename, an
    // absolute path or a backend URL. Reported rather than thrown: an
    // unreadable image must not take the rest of the edit down with it.
    final String? logoFilename;
    try {
      logoFilename = await _resolveLogoForSave(storeLogo);
    } catch (err) {
      return PrintResult(
          success: false, error: 'Could not save the logo: ${_message(err)}');
    }

    final printers = await _readAll();
    final idx = printers.indexWhere((p) => p.id == id);
    if (idx < 0) {
      return const PrintResult(success: false, error: 'Printer not found.');
    }

    final assignedGroups = _normalizeAssignedGroups(
      printerGroups: printerGroups,
      printerGroupId: printerGroupId,
      printerGroupName: printerGroupName,
      assignmentType: assignmentType,
      categoryIds: categoryIds,
      productIds: productIds,
      categoryNames: categoryNames,
      productNames: productNames,
    );
    final primaryGroup =
        assignedGroups.isNotEmpty ? assignedGroups.first : null;

    final nextLabelSize = isUsbConn
        ? UsbLabelSize.resolve(
            key: labelSize ?? printers[idx].labelSize,
            widthMm: labelWidthMm ??
                (labelSize != null ? null : printers[idx].labelWidthMm),
            heightMm: labelHeightMm ??
                (labelSize != null ? null : printers[idx].labelHeightMm),
          )
        : UsbLabelSize.standard;

    // Rebuilt rather than copied: every nullable column must be able to go
    // back to null (switching LAN → USB, removing a logo, clearing an
    // address line), which `copyWith`'s null-coalescing cannot express.
    final updatedPrinter = PrinterSettings(
      id: printers[idx].id,
      businessName: businessName ?? '',
      printerName: printerName.trim(),
      connectionType: connectionType,
      bluetoothAddress: isBtConn ? bluetoothAddress?.trim() : null,
      usbDeviceKey: connectionType == 'usb' ? usbDeviceKey : null,
      ipAddress: isNetworkConn ? ipAddress : null,
      port: isNetworkConn ? port : null,
      paperSize: paperSize ?? PaperSize.mm80,
      storeLogoPath: logoFilename,
      addrLine1: addrLine1,
      addrLine2: addrLine2,
      addrLine3: addrLine3,
      addrLine4: addrLine4,
      phoneNumber: phoneNumber,
      isDefault: printers[idx].isDefault,
      isEnabled: printers[idx].isEnabled,
      // Preserved rather than reset: both receipt toggles live on the printer
      // row, not in this form, so an edit here must not silently undo them.
      orderReceiptEnabled: printers[idx].orderReceiptEnabled,
      kitchenReceiptEnabled: printers[idx].kitchenReceiptEnabled,
      printReports: printReports ?? printers[idx].printReports,
      labelPrinterToggle: isUsbConn
          ? (labelPrinterToggle ?? printers[idx].labelPrinterToggle)
          : true,
      labelProtocol: isUsbConn
          ? UsbLabelProtocol.normalize(
              labelProtocol ?? printers[idx].labelProtocol)
          : UsbLabelProtocol.tspl,
      labelSize: nextLabelSize.key,
      labelWidthMm: nextLabelSize.widthMm,
      labelHeightMm: nextLabelSize.heightMm,
      printerGroups: assignedGroups,
      printerGroupId: primaryGroup?.id,
      printerGroupName: primaryGroup?.name,
      assignmentType: primaryGroup?.assignmentType,
      categoryIds: primaryGroup?.categoryIds ?? const [],
      productIds: primaryGroup?.productIds ?? const [],
      categoryNames: primaryGroup?.categoryNames ?? const [],
      productNames: primaryGroup?.productNames ?? const [],
    );
    printers[idx] = updatedPrinter;
    await _writeAll(printers);
    if (connectionType == 'lan' || connectionType == 'wifi') {
      _updateLanPrinterOnServer(updatedPrinter);
    }
    return const PrintResult(success: true);
  }

  /// Updates only the assigned Printer Group(s) on an existing printer.
  Future<PrintResult> updatePrinterGroups(
    int id,
    List<PrinterGroupModel> groups,
  ) async {
    final printers = await _readAll();
    final idx = printers.indexWhere((p) => p.id == id);
    if (idx < 0) {
      return const PrintResult(success: false, error: 'Printer not found.');
    }

    final normalized = _normalizeAssignedGroups(printerGroups: groups);
    final updatedPrinter = normalized.isEmpty
        ? printers[idx].copyWith(clearPrinterGroup: true)
        : printers[idx].copyWith(printerGroups: normalized);
    printers[idx] = updatedPrinter;
    await _writeAll(printers);
    if (updatedPrinter.connectionType == 'lan' ||
        updatedPrinter.connectionType == 'wifi') {
      _updateLanPrinterOnServer(updatedPrinter);
    }
    return const PrintResult(success: true);
  }

  /// `printers:delete`
  Future<PrintResult> delete(int id) async {
    final printers = await _readAll();
    final idx = printers.indexWhere((p) => p.id == id);
    if (idx >= 0) {
      final target = printers[idx];
      printers.removeAt(idx);
      await _writeAll(printers);
      if (target.connectionType == 'lan') {
        await PrinterSqlite.instance.deleteLanPrinter(id);
        _deleteLanPrinterOnServer(id);
      } else if (target.connectionType == 'wifi') {
        await PrinterSqlite.instance.deleteWifiPrinter(id);
        _deleteLanPrinterOnServer(id);
      }
    }
    return const PrintResult(success: true);
  }

  /// `printers:setDefault` — clears every other default and enables the target.
  Future<PrintResult> setDefault(int id) async {
    final printers = await _readAll();
    PrinterSettings? targetLanPrinter;
    for (var i = 0; i < printers.length; i++) {
      if (printers[i].id == id) {
        printers[i] = printers[i].copyWith(isDefault: true, isEnabled: true);
        if (printers[i].connectionType == 'lan' ||
            printers[i].connectionType == 'wifi') {
          targetLanPrinter = printers[i];
        }
      } else {
        printers[i] = printers[i].copyWith(isDefault: false);
      }
    }
    await _writeAll(printers);
    if (targetLanPrinter != null) {
      _updateLanPrinterOnServer(targetLanPrinter);
    }
    return const PrintResult(success: true);
  }

  /// `printers:toggleEnabled` — disabling a printer also clears its default.
  Future<PrintResult> toggleEnabled(int id, bool isEnabled) async {
    final printers = await _readAll();
    PrinterSettings? targetLanPrinter;
    for (var i = 0; i < printers.length; i++) {
      if (printers[i].id != id) continue;
      printers[i] = printers[i].copyWith(
        isEnabled: isEnabled,
        isDefault: isEnabled ? printers[i].isDefault : false,
      );
      if (printers[i].connectionType == 'lan' ||
          printers[i].connectionType == 'wifi') {
        targetLanPrinter = printers[i];
      }
    }
    await _writeAll(printers);
    if (targetLanPrinter != null) {
      _updateLanPrinterOnServer(targetLanPrinter);
    }
    return const PrintResult(success: true);
  }

  /// Turns one receipt type on or off for one printer.
  ///
  /// Writes only the named printer's own row, which is what makes the toggles
  /// independent: a site with ten printers has ten pairs of switches, and
  /// changing Printer 1 cannot reach Printer 2. The other receipt type on the
  /// same printer is left alone too.
  Future<PrintResult> setPrinterRole(
    int id,
    ReceiptRole role,
    bool enabled,
  ) async {
    final printers = await _readAll();
    final idx = printers.indexWhere((p) => p.id == id);
    if (idx < 0) {
      return const PrintResult(success: false, error: 'Printer not found.');
    }

    printers[idx] = printers[idx].withRole(role, enabled);
    final target = printers[idx];
    await _writeAll(printers);
    if (target.connectionType == 'lan' || target.connectionType == 'wifi') {
      _updateLanPrinterOnServer(target);
    }
    return const PrintResult(success: true);
  }

  /// Turns report printing on or off for one printer.
  ///
  /// For LAN/Wi-Fi printers: saves the setting in the local SQLite printers table.
  /// For USB/Bluetooth printers: saves the setting in SharedPreferences only (never touches SQLite).
  Future<PrintResult> togglePrintReports(int id, bool printReports) async {
    final printers = await _readAll();
    final idx = printers.indexWhere((p) => p.id == id);
    if (idx < 0) {
      return const PrintResult(success: false, error: 'Printer not found.');
    }

    printers[idx] = printers[idx].copyWith(printReports: printReports);
    final target = printers[idx];
    if (target.connectionType == 'lan') {
      await PrinterSqlite.instance.updateLanPrintReports(id, printReports ? 1 : 0);
      _updateLanPrinterOnServer(target);
    } else if (target.connectionType == 'wifi') {
      await PrinterSqlite.instance.updateWifiPrintReports(id, printReports ? 1 : 0);
      _updateLanPrinterOnServer(target);
    }
    await _writeAll(printers);
    return const PrintResult(success: true);
  }

  /// Toggles the USB **Label Printer** operating mode (USB printers only).
  ///
  /// - [regularReceiptMode] = `true` (Toggle ON): regular Order & Kitchen receipts.
  /// - [regularReceiptMode] = `false` (Toggle OFF): 30 × 50 mm Label Printer only.
  ///
  /// Strictly rejects/ignores LAN printers so LAN printer behavior and server
  /// sync are never touched.
  Future<PrintResult> toggleUsbLabelPrinter(
    int id,
    bool regularReceiptMode,
  ) async {
    final printers = await _readAll();
    final idx = printers.indexWhere((p) => p.id == id);
    if (idx < 0) {
      return const PrintResult(success: false, error: 'Printer not found.');
    }
    if (!printers[idx].isUsb) {
      return const PrintResult(
        success: false,
        error: 'Label Printer mode is available for USB printers only.',
      );
    }

    printers[idx] = printers[idx].copyWith(
      labelPrinterToggle: regularReceiptMode,
    );
    await _writeAll(printers);
    return const PrintResult(success: true);
  }

  /// Updates the wire protocol (`'tspl'` or `'escpos'`) for a USB label printer.
  Future<PrintResult> setUsbLabelProtocol(int id, String protocol) async {
    final printers = await _readAll();
    final idx = printers.indexWhere((p) => p.id == id);
    if (idx < 0) {
      return const PrintResult(success: false, error: 'Printer not found.');
    }
    if (!printers[idx].isUsb) {
      return const PrintResult(
        success: false,
        error: 'Label protocol is available for USB printers only.',
      );
    }

    printers[idx] = printers[idx].copyWith(
      labelProtocol: UsbLabelProtocol.normalize(protocol),
    );
    await _writeAll(printers);
    return const PrintResult(success: true);
  }

  /// Updates the sticker size preset & separate width/height (in mm) for one USB printer.
  ///
  /// Strictly scoped to USB printers; refuses LAN printers without modification.
  Future<PrintResult> setUsbLabelSize(
    int id,
    String sizeKey, {
    int? widthMm,
    int? heightMm,
  }) async {
    final printers = await _readAll();
    final idx = printers.indexWhere((p) => p.id == id);
    if (idx < 0) {
      return const PrintResult(success: false, error: 'Printer not found.');
    }
    if (!printers[idx].isUsb) {
      return const PrintResult(
        success: false,
        error: 'Label size is available for USB printers only.',
      );
    }

    final resolved = UsbLabelSize.resolve(
      key: sizeKey,
      widthMm: widthMm,
      heightMm: heightMm,
    );
    printers[idx] = printers[idx].copyWith(
      labelSize: resolved.key,
      labelWidthMm: resolved.widthMm,
      labelHeightMm: resolved.heightMm,
    );
    await _writeAll(printers);
    return const PrintResult(success: true);
  }

  /// All enabled USB printers currently switched to Label Printer mode (Toggle OFF).
  Future<List<PrinterSettings>> activeUsbLabelPrinters() async {
    final printers = await list();
    return printers
        .where((p) => p.isEnabled && p.isUsbLabelPrinterMode)
        .toList();
  }

  /// Whether at least one enabled USB printer is operating as a 30 × 50 mm Label Printer.
  Future<bool> hasActiveUsbLabelPrinter() async =>
      (await activeUsbLabelPrinters()).isNotEmpty;

  // ── RECEIPT ROLES ─────────────────────────────────────────────
  //
  // Which printers take which document. Every printer answers for itself, so
  // any number of them can take a document, one each, or none — and a printer
  // with both switches off stays configured and simply receives nothing.

  /// Every printer that will actually put paper out for [role], in list order.
  ///
  /// Empty means the document prints nowhere, which is a legitimate setup and
  /// not an error. A printer switched off as a device is excluded here rather
  /// than at each call site.
  Future<List<PrinterSettings>> printersForRole(ReceiptRole role) async {
    final printers = await list();
    return printers.where((p) => p.printsNow(role)).toList();
  }

  /// Whether [role] will put paper out anywhere.
  Future<bool> isRoleActive(ReceiptRole role) async {
    if ((await printersForRole(role)).isNotEmpty) return true;
    if (role == ReceiptRole.orderReceipt) {
      return InbuiltPrinterManager.instance.shouldPrintOrderReceipt();
    }
    return false;
  }

  /// Why a document is or is not printing, phrased for the person configuring
  /// it.
  ///
  /// Distinguishes the two ways of printing nothing that look identical from
  /// the outside: no printer is set to take this document at all, versus every
  /// printer that was is currently switched off. The first is a decision, the
  /// second is usually a machine somebody forgot to turn back on.
  Future<String> describeRole(ReceiptRole role) async {
    final printers = await list();
    final active = printers.where((p) => p.printsNow(role)).toList();
    final inbuiltReady = role == ReceiptRole.orderReceipt &&
        await InbuiltPrinterManager.instance.shouldPrintOrderReceipt();

    if (active.isNotEmpty || inbuiltReady) {
      final names = <String>[
        ...active.map((p) => p.printerName),
        if (inbuiltReady) InbuiltPrinterManager.instance.currentInfo.displayName,
      ];
      return 'Printing to ${names.join(', ')}.';
    }

    if (printers.isEmpty) {
      final info = InbuiltPrinterManager.instance.currentInfo;
      if (role == ReceiptRole.orderReceipt && info.isReady) {
        return 'Off — ${info.displayName} Order Receipt is switched off.';
      }
      return 'No printers are set up.';
    }

    final inactive = printers
        .where((p) => !p.isUsbLabelPrinterMode && p.prints(role))
        .toList();
    if (inactive.isNotEmpty) {
      return 'Off — ${inactive.map((p) => p.printerName).join(', ')} '
          '${inactive.length == 1 ? 'is' : 'are'} inactive.';
    }
    return 'Off — no printer is set to print this.';
  }

  /// True when at least one enabled printer will take a kitchen ticket.
  Future<bool> hasKitchenPrinter() => isRoleActive(ReceiptRole.kitchenReceipt);

  // ── MIGRATION ─────────────────────────────────────────────────

  /// Folds the old one-printer-per-document routing table into per-printer
  /// flags, exactly once.
  ///
  /// Skipping this and letting the defaults stand would be a visible
  /// regression: every printer defaults to taking both documents, so a site
  /// that had receipts pointed at the counter and tickets at the pass would
  /// wake up printing both on both. The stored routing is the only record of
  /// what those tills were actually doing, so it is read and stamped on.
  ///
  /// An install with no routing table has nothing to preserve and keeps the
  /// defaults, which is also what a brand-new printer gets.
  Future<void> _ensureMigrated() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_prefsMigratedKey) ?? false) return;

    // Written before the work, not after: a migration that throws halfway
    // would otherwise run again on the next launch and stamp its half-applied
    // result over whatever the operator had since corrected.
    await prefs.setBool(_prefsMigratedKey, true);

    final raw = prefs.getString(_prefsRoutingKey);
    if (raw == null || raw.isEmpty) return;

    final LegacyReceiptRouting routing;
    try {
      routing =
          LegacyReceiptRouting.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      // Corrupt routing leaves the defaults in place — both documents on every
      // printer. Too much paper is recoverable in a way that silently printing
      // nothing is not.
      return;
    }

    final printers = await _readAll();
    if (printers.isEmpty) return;

    for (var i = 0; i < printers.length; i++) {
      final printer = printers[i];
      printers[i] = printer.copyWith(
        orderReceiptEnabled:
            routing.routedTo(ReceiptRole.orderReceipt, printer.id),
        kitchenReceiptEnabled:
            routing.routedTo(ReceiptRole.kitchenReceipt, printer.id),
      );
    }
    await _writeAll(printers);

    // The routing table has been consumed. Removing it stops a later read
    // finding a stale copy and makes it obvious the flags are now the truth.
    await prefs.remove(_prefsRoutingKey);
  }

  // ── PRINTING ──────────────────────────────────────────────────

  /// Optional test seam to intercept dispatched print payloads for USB & LAN printers.
  @visibleForTesting
  Future<void> Function(PrinterSettings printer, ReceiptData receiptData)?
      sendReceiptOverride;

  /// Optional test seam to intercept dispatched 30 × 50 mm USB product label payloads.
  @visibleForTesting
  Future<void> Function(
    PrinterSettings printer,
    ReceiptData receiptData,
    Uint8List labelBytes,
  )? sendLabelOverride;

  /// Loads cached printer groups from SharedPreferences if memory cache is empty.
  Future<void> _ensurePrinterGroupsLoadedFromPrefs() async {
    if (_cachedPrinterGroups.isNotEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('cached_printer_groups');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as List;
        _cachedPrinterGroups = decoded
            .whereType<Map>()
            .map((e) => PrinterGroupModel.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
    } catch (_) {}
  }

  /// Routes one receipt to one printer, LAN over raw TCP or USB via the
  /// serialized per-printer FIFO queue so background auto-prints and manual
  /// cashier prints targeting the same printer never overlap.
  Future<void> sendReceiptToPrinter(
    PrinterSettings printer,
    ReceiptData receiptData,
  ) async {
    // Defense in depth: a USB printer in Label Printer mode must NEVER receive
    // regular Order Receipts, Kitchen Receipts, or Void Tickets.
    if (printer.isUsbLabelPrinterMode) {
      return;
    }

    final payload = receiptData.copyWith(paperSize: printer.paperSize);

    await PrinterJobQueue.instance.enqueue(
      PrinterJobQueue.printerLogicalKey(printer),
      () async {
        if (sendReceiptOverride != null) {
          await sendReceiptOverride!(printer, payload);
          return;
        }

        if (printer.connectionType == 'lan') {
          final buffer = await buildReceiptBuffer(payload);
          await sendToLanPrinter(printer.ipAddress, printer.port, buffer);
        } else if (printer.connectionType == 'wifi') {
          final buffer = await buildReceiptBuffer(payload);
          await sendToWifiPrinter(printer.ipAddress, printer.port, buffer);
        } else if (printer.connectionType == 'bluetooth') {
          await printViaBluetooth(
            address: printer.bluetoothAddress ?? '',
            receipt: payload,
          );
        } else {
          await printViaUsb(
            // The name is what the operator reads; the key is what the platform
            // answers to. They are the same string on Windows and on anything
            // saved before the two were split, hence the fallback.
            deviceName: printer.usbDeviceKey ?? printer.printerName,
            receipt: payload,
          );
        }
      },
    );
  }

  Future<void> _sendRawLabelBytes(
    PrinterSettings printer,
    ReceiptData labelReceipt,
    Uint8List labelBytes,
  ) async {
    await PrinterJobQueue.instance.enqueue(
      PrinterJobQueue.printerLogicalKey(printer),
      () async {
        if (sendLabelOverride != null) {
          await sendLabelOverride!(printer, labelReceipt, labelBytes);
          return;
        }
        await sendRawToUsb(
          deviceName: printer.usbDeviceKey ?? printer.printerName,
          bytes: labelBytes,
        );
      },
    );
  }

  /// `printers:testPrint` — prints a fixed sample to one printer.
  ///
  /// When a USB printer is in Label Printer mode (`isUsbLabelPrinterMode`),
  /// automatically sends a 30 × 50 mm sample product label instead of a receipt.
  Future<PrintResult> testPrint(
    int id, {
    PrintDocument document = PrintDocument.receipt,
  }) async {
    final printer = await getById(id);
    if (printer == null) {
      return const PrintResult(success: false, error: 'Printer not found.');
    }

    if (printer.isUsbLabelPrinterMode) {
      return testPrintLabel(id);
    }

    final isKitchen = document == PrintDocument.kitchenTicket;

    final logoBytes = await readLogoBytes(printer.storeLogoPath);
    final sampleReceipt = ReceiptData(
      businessName: printer.businessName.isEmpty
          ? 'Test print'
          : printer.businessName,
      logoBytes: logoBytes,
      addrLine1: printer.addrLine1,
      addrLine2: printer.addrLine2,
      addrLine3: printer.addrLine3,
      addrLine4: printer.addrLine4,
      phoneNumber: printer.phoneNumber,
      order: ReceiptOrder(
        orderNumber: 'TEST-0001',
        status: 'test print',
        subtotal: isKitchen ? null : 100,
        discount: 0,
        total: 100,
        orderType: isKitchen ? 'DineIn' : null,
        tableName: isKitchen ? 'Test table' : null,
      ),
      // A kitchen sample exercises both sections, so the test proves the whole
      // amendment layout rather than only the half a first ticket uses.
      items: const [
        ReceiptItem(
          cartItemId: 0,
          quantity: 1,
          name: 'Sample item',
          lineTotal: 100,
        ),
      ],
      voidedItems: isKitchen
          ? const [
              ReceiptItem(
                cartItemId: 1,
                quantity: 2,
                name: 'Sample voided item',
                lineTotal: 0,
              ),
            ]
          : const [],
      kitchenAmendment: isKitchen,
      document: document,
      paperSize: printer.paperSize,
    );

    try {
      await sendReceiptToPrinter(printer, sampleReceipt);
      return const PrintResult(success: true);
    } catch (err) {
      return PrintResult(
          success: false, error: 'Test print failed: ${_message(err)}');
    }
  }

  /// Sends a single sample 30 × 50 mm product label to one USB printer.
  Future<PrintResult> testPrintLabel(int id) async {
    final printer = await getById(id);
    if (printer == null) {
      return const PrintResult(success: false, error: 'Printer not found.');
    }
    if (!printer.isUsb) {
      return const PrintResult(
        success: false,
        error: 'Label printing is supported on USB printers only.',
      );
    }

    final labelCfg = await SettingsService.instance.getLabelPrintingSettings();
    final sampleReceipt = buildSampleProductLabelReceipt(printer);
    final labels = buildProductLabelsFromReceipt(
      sampleReceipt,
      showModifiers: labelCfg.showModifiers,
      showModifierPrice: labelCfg.showModifierPrice,
    );
    final size = printer.resolvedLabelSize;
    final bytes = await buildProductLabelsBytesAsync(
      labels,
      protocol: printer.labelProtocol,
      widthMm: size.widthMm,
      heightMm: size.heightMm,
    );

    try {
      await _sendRawLabelBytes(printer, sampleReceipt, bytes);
      return PrintResult(success: true, printerName: printer.printerName);
    } catch (err) {
      return PrintResult(
        success: false,
        error: 'Test label print failed: ${_message(err)}',
      );
    }
  }

  /// Sends an independent Logo & Text sticker to one active USB printer in
  /// Label Printer mode (`isUsbLabelPrinterMode == true`).
  ///
  /// Completely independent of product label printing, order/kitchen receipts,
  /// and barcode export/printing.
  Future<PrintResult> printLogoAndTextLabel(
    int id, {
    required Uint8List logoBytes,
    String topText = '',
    LogoTextAlignment alignment = LogoTextAlignment.center,
    bool enabled = true,
  }) async {
    if (!enabled) {
      return const PrintResult(
        success: false,
        error: 'Print Logo is disabled.',
      );
    }
    if (logoBytes.isEmpty) {
      return const PrintResult(
        success: false,
        error: 'Please select a logo to print.',
      );
    }

    final printer = await getById(id);
    if (printer == null) {
      return const PrintResult(success: false, error: 'Printer not found.');
    }
    if (!printer.isEnabled || !printer.isUsbLabelPrinterMode) {
      return const PrintResult(
        success: false,
        error: 'Logo printing requires an active USB Label Printer (toggle OFF).',
      );
    }

    final size = printer.resolvedLabelSize;
    final bytes = await buildLogoAndTextLabelBytes(
      logoBytes: logoBytes,
      topText: topText,
      alignment: alignment,
      protocol: printer.labelProtocol,
      widthMm: size.widthMm,
      heightMm: size.heightMm,
    );
    if (bytes.isEmpty) {
      return const PrintResult(
        success: false,
        error: 'Could not encode logo image for label printer.',
      );
    }

    final jobReceipt = ReceiptData(
      businessName:
          printer.businessName.trim().isNotEmpty ? printer.businessName.trim() : 'IQ POS',
      order: ReceiptOrder(
        orderNumber: 'LOGO-LABEL',
        status: 'logo label',
        subtotal: 0,
        total: 0,
        orderType: 'QuickSale',
        createdAt: DateTime.now(),
      ),
      items: const [],
      paperSize: printer.paperSize,
      document: PrintDocument.receipt,
    );

    try {
      await _sendRawLabelBytes(printer, jobReceipt, bytes);
      return PrintResult(success: true, printerName: printer.printerName);
    } catch (err) {
      return PrintResult(
        success: false,
        error: 'Logo label print failed: ${_message(err)}',
      );
    }
  }

  /// Prints individual 30 × 50 mm product labels exclusively to enabled USB
  /// printers in Label Printer mode (`isUsbLabelPrinterMode == true`).
  ///
  /// Never prints to LAN printers, built-in receipt printers, or USB printers
  /// with Label Printer toggle ON (regular receipt mode).
  Future<PrintResult> printProductLabels(
    ReceiptData receiptData, {
    bool forceReprint = false,
    bool isIncrementalDelta = false,
  }) {
    final orderKey = (receiptData.order.orderNumber ?? '').trim().toLowerCase();
    final lockKey = orderKey.isEmpty ? 'labels:anon' : 'labels:order:$orderKey';
    return PrinterJobQueue.instance.enqueue(
      lockKey,
      () => _printProductLabelsSerialized(
        receiptData,
        forceReprint: forceReprint,
        isIncrementalDelta: isIncrementalDelta,
      ),
    );
  }

  /// Returns `true` only when the item's product has per-product label printing
  /// enabled (`label_printer_enabled == 1`, default OFF).
  ///
  /// Live [ProductCatalog] state overrides any snapshot flag on [item] so
  /// toggling a product in Inventory or Admin Panel takes effect immediately.
  static bool isReceiptItemLabelEnabled(ReceiptItem item) {
    final pId = item.productId;
    if (pId != null && pId > 0) {
      final cached = ProductCatalog.instance.productById(pId);
      if (cached != null) {
        return cached.labelPrinterEnabled;
      }
    }
    return item.labelPrinterEnabled == true;
  }

  Future<PrintResult> _printProductLabelsSerialized(
    ReceiptData receiptData, {
    required bool forceReprint,
    required bool isIncrementalDelta,
  }) async {
    if (isRefundReceiptData(receiptData)) {
      return const PrintResult(success: false, error: 'No printable label items.');
    }

    final labelPrinters = await activeUsbLabelPrinters();
    if (labelPrinters.isEmpty) {
      return const PrintResult(
        success: false,
        error: 'No USB Label Printer is currently active.',
      );
    }

    final eligibleItems =
        receiptData.items.where(isReceiptItemLabelEnabled).toList();
    if (eligibleItems.isEmpty) {
      return const PrintResult(
        success: true,
        printerName: 'No label-enabled items',
      );
    }

    final resolved = _selectUnprintedLabelItems(
      receiptData.copyWith(items: eligibleItems),
      forceReprint: forceReprint,
      isIncrementalDelta: isIncrementalDelta,
    );
    if (resolved.items.isEmpty) {
      return const PrintResult(
        success: true,
        printerName: 'Already labeled',
      );
    }

    final labelCfg = await SettingsService.instance.getLabelPrintingSettings();
    final labelPayload = receiptData.copyWith(
      items: resolved.items,
      document: PrintDocument.receipt,
    );
    final labels = buildProductLabelsFromReceipt(
      labelPayload,
      showModifiers: labelCfg.showModifiers,
      showModifierPrice: labelCfg.showModifierPrice,
    );
    if (labels.isEmpty) {
      return const PrintResult(success: false, error: 'No product labels to print.');
    }

    final printed = <String>[];
    final failures = <String>[];

    for (final printer in labelPrinters) {
      try {
        final effectivePayload = labelPayload.businessName?.trim().isNotEmpty == true
            ? labelPayload
            : labelPayload.copyWith(businessName: printer.businessName);
        final effectiveLabels = buildProductLabelsFromReceipt(
          effectivePayload,
          showModifiers: labelCfg.showModifiers,
          showModifierPrice: labelCfg.showModifierPrice,
        );
        final size = printer.resolvedLabelSize;
        final bytes = await buildProductLabelsBytesAsync(
          effectiveLabels,
          protocol: printer.labelProtocol,
          widthMm: size.widthMm,
          heightMm: size.heightMm,
        );
        if (bytes.isEmpty) continue;
        await _sendRawLabelBytes(printer, effectivePayload, bytes);
        printed.add(printer.printerName);
      } catch (err) {
        failures.add('${printer.printerName}: ${_message(err)}');
      }
    }

    if (printed.isNotEmpty) {
      resolved.commit();
      return PrintResult(
        success: true,
        printerName: printed.join(', '),
        error: failures.isEmpty ? null : 'Failed on: ${failures.join('; ')}',
      );
    }

    return PrintResult(
      success: false,
      error: failures.isNotEmpty
          ? 'Label printing failed on ${failures.join('; ')}'
          : 'No product labels printed.',
    );
  }

  ({List<ReceiptItem> items, VoidCallback commit}) _selectUnprintedLabelItems(
    ReceiptData receiptData, {
    required bool forceReprint,
    required bool isIncrementalDelta,
  }) {
    final activeItems = extractNonRefundedItems(receiptData.items);
    if (activeItems.isEmpty) {
      return (items: const [], commit: () {});
    }

    final orderKey = (receiptData.order.orderNumber ?? '').trim().toLowerCase();
    if (forceReprint ||
        orderKey.isEmpty ||
        orderKey == 'test-0001' ||
        orderKey == 'test-01') {
      return (items: activeItems, commit: () {});
    }

    final existing = Map<String, int>.from(
      _printedOrderLabelCounts[orderKey] ?? const {},
    );
    final selected = <ReceiptItem>[];

    if (isIncrementalDelta) {
      for (final item in activeItems) {
        selected.add(item);
        final ikey = _labelItemKey(item);
        existing[ikey] = (existing[ikey] ?? 0) + item.quantity;
      }
    } else {
      final seenSnapshot = <String, int>{};
      for (final item in activeItems) {
        final ikey = _labelItemKey(item);
        final prevSnapshotTotal = seenSnapshot[ikey] ?? 0;
        final nextSnapshotTotal = prevSnapshotTotal + item.quantity;
        seenSnapshot[ikey] = nextSnapshotTotal;

        final alreadyPrinted = existing[ikey] ?? 0;
        if (nextSnapshotTotal <= alreadyPrinted) {
          continue;
        }

        final deltaQty = nextSnapshotTotal -
            (alreadyPrinted > prevSnapshotTotal
                ? alreadyPrinted
                : prevSnapshotTotal);
        if (deltaQty <= 0) continue;

        final unitPrice =
            item.quantity > 0 ? (item.lineTotal / item.quantity) : 0.0;
        selected.add(
          deltaQty == item.quantity
              ? item
              : item.copyWith(
                  quantity: deltaQty,
                  lineTotal: unitPrice * deltaQty,
                ),
        );
        existing[ikey] = nextSnapshotTotal;
      }
    }

    return (
      items: selected,
      commit: () {
        if (_printedOrderLabelCounts.length >= 200 &&
            !_printedOrderLabelCounts.containsKey(orderKey)) {
          _printedOrderLabelCounts.remove(_printedOrderLabelCounts.keys.first);
        }
        _printedOrderLabelCounts[orderKey] = existing;
      },
    );
  }

  static String _labelItemKey(ReceiptItem item) {
    final combos = item.comboItems.map((c) => c.name.trim()).join(',');
    final mods = item.selectedModifiers.map((m) => m.name.trim()).join(',');
    final raw = item.rawSubLines.map((r) => r.trim()).join(',');
    return '${item.productId ?? 0}|${item.name.trim().toLowerCase()}|$combos|$mods|$raw';
  }

  /// `printers:printReceipt` — sends a job to every printer set to take its
  /// document.
  ///
  /// Dispatches on [ReceiptData.document], so a caller that only knows it is
  /// holding a receipt or a ticket never has to know which machines take
  /// either. The two documents are configured independently on every printer;
  /// either can be off anywhere without affecting the other.
  Future<PrintResult> printReceipt(ReceiptData receiptData) {
    if (receiptData.document == PrintDocument.voidTicket) {
      return printVoidReceipt(receiptData);
    }
    return receiptData.document == PrintDocument.kitchenTicket
        ? printKitchenReceipt(receiptData)
        : printOrderReceipt(receiptData);
  }

  /// Resolves store branding & paper size for the built-in printer so a
  /// SUNMI/iMin/PAX device prints identical Order Receipt content even when no
  /// manual LAN/USB printer has been configured yet.
  Future<ReceiptData> _buildInbuiltOrderReceiptPayload(
    ReceiptData base,
    InbuiltPrinterInfo inbuilt,
  ) async {
    final printers = await list();
    final defaultPrinter = await getDefaultPrinterInfo();
    final enabledOrderPrinters =
        printers.where((p) => p.printsNow(ReceiptRole.orderReceipt)).toList();
    final brandingSource = defaultPrinter ??
        (enabledOrderPrinters.isNotEmpty ? enabledOrderPrinters.first : null);

    final bizConfig = BusinessModuleService.instance.currentConfig;
    final storedUser = await AuthService.instance.getStoredUser();

    String? pickNonEmpty(List<String?> candidates) {
      for (final c in candidates) {
        final trimmed = c?.trim() ?? '';
        if (trimmed.isNotEmpty) return trimmed;
      }
      return null;
    }

    final resolvedBusinessName = pickNonEmpty([
          base.businessName,
          brandingSource?.businessName,
          bizConfig.companyName,
          storedUser?.companyName,
        ]) ??
        'Store';

    final addrLine1 = pickNonEmpty([
      base.addrLine1,
      brandingSource?.addrLine1,
      bizConfig.addrLine1,
      storedUser?.addrLine1,
      bizConfig.address,
      storedUser?.address,
    ]);
    final addrLine2 = pickNonEmpty([
      base.addrLine2,
      brandingSource?.addrLine2,
      bizConfig.addrLine2,
      storedUser?.addrLine2,
    ]);
    final addrLine3 = pickNonEmpty([base.addrLine3, brandingSource?.addrLine3]);
    final addrLine4 = pickNonEmpty([base.addrLine4, brandingSource?.addrLine4]);
    final phoneNumber = pickNonEmpty([
      base.phoneNumber,
      brandingSource?.phoneNumber,
      bizConfig.phone,
      storedUser?.phone,
    ]);

    Uint8List? logoBytes = base.logoBytes;
    if (logoBytes == null || logoBytes.isEmpty) {
      final logoPath = pickNonEmpty([
        brandingSource?.storeLogoPath,
        bizConfig.logoPath,
        bizConfig.logoUrl,
        storedUser?.logoPath,
      ]);
      logoBytes = await readLogoBytes(logoPath);
    }

    return ReceiptData(
      businessName: resolvedBusinessName,
      logoBytes: logoBytes,
      addrLine1: addrLine1,
      addrLine2: addrLine2,
      addrLine3: addrLine3,
      addrLine4: addrLine4,
      phoneNumber: phoneNumber,
      order: base.order,
      items: base.items,
      paperSize: inbuilt.paperSize,
      document: base.document,
      voidedItems: base.voidedItems,
      kitchenAmendment: base.kitchenAmendment,
      showUserNameOnReceipt: base.showUserNameOnReceipt,
      showUserRoleOnReceipt: base.showUserRoleOnReceipt,
      showCustomerDetailsOnReceipt: base.showCustomerDetailsOnReceipt,
      receiptUserName: base.receiptUserName,
      receiptUserRole: base.receiptUserRole,
      showProductTaxInSummary: base.showProductTaxInSummary,
      productWiseTaxPrint: base.productWiseTaxPrint,
    );
  }

  /// Sends a test Order Receipt to the detected built-in printer (SUNMI/iMin/PAX)
  /// using the exact same ESC/POS Order Receipt builder used by LAN & USB.
  Future<PrintResult> testPrintInbuilt() async {
    final info = await InbuiltPrinterManager.instance
        .autoDetectAndInitialize(forceRefresh: true);
    if (!info.isReady) {
      return PrintResult(
        success: false,
        error: info.statusText.isNotEmpty
            ? info.statusText
            : 'No supported built-in printer detected on this device.',
      );
    }

    final sampleReceipt = ReceiptData(
      businessName: '',
      order: const ReceiptOrder(
        orderNumber: 'TEST-0001',
        status: 'test print',
        subtotal: 100,
        discount: 0,
        total: 100,
      ),
      items: const [
        ReceiptItem(
          cartItemId: 0,
          quantity: 1,
          name: 'Sample item',
          lineTotal: 100,
        ),
      ],
      document: PrintDocument.receipt,
      paperSize: info.paperSize,
    );

    try {
      final payload = await _buildInbuiltOrderReceiptPayload(sampleReceipt, info);
      final buffer = await buildReceiptBuffer(payload);
      await InbuiltPrinterManager.instance.printRawEscPos(
        buffer,
        paperSize: payload.paperSize,
      );
      return PrintResult(success: true, printerName: info.displayName);
    } catch (err) {
      return PrintResult(
        success: false,
        error: 'Test print failed: ${_message(err)}',
      );
    }
  }

  Future<PrintResult?> _dispatchUsbLabelsIfActive(
    ReceiptData receiptData, {
    bool isIncrementalDelta = false,
  }) async {
    if (isRefundReceiptData(receiptData)) return null;
    final hasLabel = await hasActiveUsbLabelPrinter();
    if (!hasLabel) return null;
    return printProductLabels(
      receiptData,
      isIncrementalDelta: isIncrementalDelta,
    );
  }

  Future<ReceiptData> _resolveOrderReceiptDisplay(ReceiptData base) async {
    final needsCfg = base.showUserNameOnReceipt == null ||
        base.showUserRoleOnReceipt == null ||
        base.showCustomerDetailsOnReceipt == null ||
        base.showProductTaxInSummary == null ||
        base.productWiseTaxPrint == null;
    final cfg = needsCfg
        ? await SettingsService.instance.getOrderReceiptDisplaySettings()
        : null;

    final showUserName = base.showUserNameOnReceipt ?? cfg!.showUserName;
    final showUserRole = showUserName &&
        (base.showUserRoleOnReceipt ?? cfg!.effectiveShowUserRole);
    final showCustomer =
        base.showCustomerDetailsOnReceipt ?? cfg!.showCustomerName;
    final showProdTaxSummary =
        base.showProductTaxInSummary ?? cfg!.showProductTaxInSummary;
    final prodWiseTaxPrint =
        base.productWiseTaxPrint ?? cfg!.productWiseTaxPrint;

    String? userName = base.receiptUserName;
    String? userRole = base.receiptUserRole;
    if (showUserName &&
        ((userName == null || userName.trim().isEmpty) ||
            (showUserRole && (userRole == null || userRole.trim().isEmpty)))) {
      final user = await AuthService.instance.getStoredUser();
      if (user != null) {
        if (userName == null || userName.trim().isEmpty) {
          userName = user.username.trim().isNotEmpty
              ? user.username.trim()
              : user.ownerName.trim();
        }
        if (userRole == null || userRole.trim().isEmpty) {
          userRole = user.role.trim();
        }
      }
    }

    return base.copyWith(
      showUserNameOnReceipt: showUserName,
      showUserRoleOnReceipt: showUserRole,
      showCustomerDetailsOnReceipt: showCustomer,
      receiptUserName: userName,
      receiptUserRole: userRole,
      showProductTaxInSummary: showProdTaxSummary,
      productWiseTaxPrint: prodWiseTaxPrint,
    );
  }

  /// The customer's copy, to every printer with Order Receipt switched on
  /// plus an active built-in thermal printer (SUNMI, iMin, PAX) when present,
  /// and individual 30 × 50 mm product labels on any active USB Label Printer.
  Future<PrintResult> printOrderReceipt(ReceiptData receiptData) async {
    final base = await _resolveOrderReceiptDisplay(
      receiptData.copyWith(document: PrintDocument.receipt),
    );
    final orderPrinters = await printersForRole(ReceiptRole.orderReceipt);
    final inbuiltActive =
        await InbuiltPrinterManager.instance.shouldPrintOrderReceipt();

    if (orderPrinters.isEmpty && !inbuiltActive) {
      final labelResult = await _dispatchUsbLabelsIfActive(base);
      if (labelResult != null) {
        return labelResult;
      }
      return PrintResult(
        success: false,
        error: await describeRole(ReceiptRole.orderReceipt),
      );
    }

    // Preserve exact legacy return path when no built-in printer is active.
    if (!inbuiltActive) {
      final roleRes = await _printForRole(ReceiptRole.orderReceipt, base);
      await _dispatchUsbLabelsIfActive(base);
      return roleRes;
    }

    final printed = <String>[];
    final failures = <String>[];

    final inbuilt = InbuiltPrinterManager.instance.currentInfo;
    try {
      final inbuiltPayload =
          await _buildInbuiltOrderReceiptPayload(base, inbuilt);
      final buffer = await buildReceiptBuffer(inbuiltPayload);
      await InbuiltPrinterManager.instance.printRawEscPos(
        buffer,
        paperSize: inbuiltPayload.paperSize,
      );
      printed.add(inbuilt.displayName);
    } catch (err) {
      failures.add('${inbuilt.displayName}: ${_message(err)}');
    }

    if (orderPrinters.isNotEmpty) {
      final roleResult = await _printForRole(ReceiptRole.orderReceipt, base);
      if (roleResult.success &&
          roleResult.printerName != null &&
          roleResult.printerName!.trim().isNotEmpty) {
        for (final name in roleResult.printerName!.split(',')) {
          final trimmed = name.trim();
          if (trimmed.isNotEmpty && !printed.contains(trimmed)) {
            printed.add(trimmed);
          }
        }
      }
      if (roleResult.error != null && roleResult.error!.trim().isNotEmpty) {
        failures.add(roleResult.error!);
      }
    }

    await _dispatchUsbLabelsIfActive(base);

    if (printed.isEmpty) {
      return PrintResult(
        success: false,
        error: failures.isNotEmpty
            ? 'Printing failed on ${failures.join('; ')}'
            : await describeRole(ReceiptRole.orderReceipt),
      );
    }

    return PrintResult(
      success: true,
      printerName: printed.join(', '),
      error: failures.isEmpty ? null : failures.join('; '),
    );
  }

  /// The kitchen's copy, to every printer with Kitchen Receipt switched on,
  /// plus individual 30 × 50 mm product labels on any active USB Label Printer.
  Future<PrintResult> printKitchenReceipt(
    ReceiptData receiptData, {
    bool isIncrementalDelta = false,
  }) async {
    final kitchenPayload =
        receiptData.copyWith(document: PrintDocument.kitchenTicket);
    final kitchenPrinters = await printersForRole(ReceiptRole.kitchenReceipt);

    PrintResult? kitchenResult;
    if (kitchenPrinters.isNotEmpty) {
      kitchenResult =
          await _printForRole(ReceiptRole.kitchenReceipt, kitchenPayload);
    }

    final labelResult = await _dispatchUsbLabelsIfActive(
      receiptData,
      isIncrementalDelta: isIncrementalDelta,
    );

    if (kitchenResult != null) {
      return kitchenResult;
    }
    if (labelResult != null) {
      return labelResult;
    }
    return _printForRole(ReceiptRole.kitchenReceipt, kitchenPayload);
  }

  /// Filters [items] against a single [PrinterGroupModel] rule.
  List<ReceiptItem> filterItemsForPrinterGroup(
    PrinterGroupModel group,
    List<ReceiptItem> items,
  ) {
    if (items.isEmpty || !group.hasItemFilter) {
      return items;
    }

    final type = group.assignmentType.trim().toLowerCase();
    if (type == 'category') {
      if (group.categoryIds.isEmpty) return items;
      final allowed = group.categoryIds.toSet();
      return items.where((item) {
        final catId = item.categoryId ??
            (item.productId != null
                ? ProductCatalog.instance.productById(item.productId!)?.categoryId
                : null);
        return catId != null && allowed.contains(catId);
      }).toList();
    } else if (type == 'product') {
      if (group.productIds.isEmpty) return items;
      final allowed = group.productIds.toSet();
      return items.where((item) {
        return item.productId != null && allowed.contains(item.productId!);
      }).toList();
    }

    return items;
  }

  /// Filters receipt items for a specific printer based on its assigned Printer Group(s).
  ///
  /// Printer Group filtering applies ONLY to Kitchen Receipts
  /// (`role == ReceiptRole.kitchenReceipt`). Order Receipts always ignore
  /// Printer Group configurations and print all products in the order.
  ///
  /// If no Printer Group is assigned (or none filters items), all items are returned.
  List<ReceiptItem> filterItemsForPrinter(
    PrinterSettings printer,
    List<ReceiptItem> items, {
    ReceiptRole role = ReceiptRole.kitchenReceipt,
  }) {
    if (role != ReceiptRole.kitchenReceipt || !printer.hasItemFilter || items.isEmpty) {
      return items;
    }

    final groups = printer.effectivePrinterGroups;
    if (groups.isEmpty) return items;
    if (groups.length == 1) {
      return filterItemsForPrinterGroup(groups.first, items);
    }

    final matched = <ReceiptItem>{};
    for (final g in groups) {
      if (!g.hasItemFilter) return items;
      matched.addAll(filterItemsForPrinterGroup(g, items));
    }
    return items.where(matched.contains).toList();
  }

  ReceiptData _buildPrinterPayload(
    PrinterSettings printer,
    ReceiptData base, {
    required Uint8List? logoBytes,
    required List<ReceiptItem> items,
    required List<ReceiptItem> voidedItems,
    String? printerGroupName,
  }) {
    // Built explicitly (not via copyWith) because the printer's own
    // branding must replace these fields even when it defines none — the
    // same unconditional override the JS spread performs.
    return ReceiptData(
      businessName: base.businessName,
      logoBytes: logoBytes,
      addrLine1: printer.addrLine1,
      addrLine2: printer.addrLine2,
      addrLine3: printer.addrLine3,
      addrLine4: printer.addrLine4,
      phoneNumber: printer.phoneNumber,
      order: base.order,
      items: items,
      paperSize: base.paperSize,
      document: base.document,
      voidedItems: voidedItems,
      kitchenAmendment: base.kitchenAmendment,
      printerGroupName: printerGroupName,
      showUserNameOnReceipt: base.showUserNameOnReceipt,
      showUserRoleOnReceipt: base.showUserRoleOnReceipt,
      showCustomerDetailsOnReceipt: base.showCustomerDetailsOnReceipt,
      receiptUserName: base.receiptUserName,
      receiptUserRole: base.receiptUserRole,
      showProductTaxInSummary: base.showProductTaxInSummary,
      productWiseTaxPrint: base.productWiseTaxPrint,
    );
  }

  /// A VOID ticket, to every printer set to take Kitchen Receipts and Order Receipts.
  ///
  /// Deduplicated by printer ID so a machine taking both roles prints the void ticket
  /// exactly once. If no roles are set, falls back to any enabled printer.
  Future<PrintResult> printVoidReceipt(ReceiptData receiptData) async {
    final payload = receiptData.copyWith(document: PrintDocument.voidTicket);

    final kitchenPrinters = await printersForRole(ReceiptRole.kitchenReceipt);
    final orderPrinters = await printersForRole(ReceiptRole.orderReceipt);

    final targetMap = <int, PrinterSettings>{};
    for (final p in kitchenPrinters) {
      targetMap[p.id] = p;
    }
    for (final p in orderPrinters) {
      targetMap[p.id] = p;
    }

    if (targetMap.isEmpty) {
      final allPrinters = await list();
      for (final p in allPrinters) {
        if (p.isEnabled && !p.isUsbLabelPrinterMode) {
          targetMap[p.id] = p;
        }
      }
    }

    if (targetMap.isEmpty) {
      return const PrintResult(
        success: false,
        error: 'No active printer configured to print void ticket.',
      );
    }

    await _ensurePrinterGroupsLoadedFromPrefs();
    final printed = <String>[];
    final failures = <String>[];

    for (final rawPrinter in targetMap.values) {
      final printer = _resolvePrinterWithGroup(rawPrinter);
      try {
        // Printer Group filtering applies only to Kitchen Receipts. Printers
        // enabled for Order Receipts print all items; kitchen-only printers
        // filter voided items to their assigned Printer Group(s).
        final applyGroupFilter =
            printer.kitchenReceiptEnabled && !printer.orderReceiptEnabled;
        final filteredItems = applyGroupFilter
            ? filterItemsForPrinter(
                printer,
                payload.items,
                role: ReceiptRole.kitchenReceipt,
              )
            : payload.items;
        final filteredVoided = applyGroupFilter
            ? filterItemsForPrinter(
                printer,
                payload.voidedItems,
                role: ReceiptRole.kitchenReceipt,
              )
            : payload.voidedItems;

        // If a kitchen-only printer has a group filter and no matching items,
        // skip to prevent empty void tickets.
        if (applyGroupFilter &&
            printer.hasItemFilter &&
            filteredItems.isEmpty &&
            filteredVoided.isEmpty) {
          continue;
        }

        final logoBytes = await readLogoBytes(printer.storeLogoPath);
        final printerPayload = _buildPrinterPayload(
          printer,
          payload,
          logoBytes: logoBytes,
          items: filteredItems,
          voidedItems: filteredVoided,
        );
        await sendReceiptToPrinter(printer, printerPayload);
        printed.add(printer.printerName);
      } catch (err) {
        failures.add('${printer.printerName}: ${_message(err)}');
      }
    }

    if (printed.isEmpty) {
      if (failures.isNotEmpty) {
        return PrintResult(
          success: false,
          error: 'Void printing failed on ${failures.join('; ')}',
        );
      }
      return const PrintResult(
        success: true,
        printerName: 'None (no matching void items for printer groups)',
      );
    }

    return PrintResult(
      success: true,
      printerName: printed.join(', '),
      error: failures.isEmpty ? null : 'Void printing failed on ${failures.join('; ')}',
    );
  }

  /// One document, every printer configured for it, one attempt each.
  ///
  /// Each printer is attempted on its own and a failure is recorded rather
  /// than thrown. That is the whole point of the loop: a pass printer that is
  /// offline, jammed or unplugged must not stop the counter printer from
  /// producing the customer's receipt, and neither must abort the sale that
  /// triggered them — the callers are order flows.
  ///
  /// Succeeds when at least one printer took the job. Callers use that to
  /// decide whether the document reached paper at all; the error text names
  /// every machine that did not, so a half-failure is still diagnosable.
  Future<PrintResult> _printForRole(
    ReceiptRole role,
    ReceiptData receiptData,
  ) async {
    final printers = await printersForRole(role);
    if (printers.isEmpty) {
      return PrintResult(success: false, error: await describeRole(role));
    }

    final applyPrinterGroup = role == ReceiptRole.kitchenReceipt;
    if (applyPrinterGroup) {
      await _ensurePrinterGroupsLoadedFromPrefs();
    }
    final printed = <String>[];
    final failures = <String>[];

    // Sequential, not concurrent. Two USB jobs racing into the Windows spooler
    // is how interleaved ESC/POS bytes produce two unreadable receipts, and a
    // second printer starting a moment later costs nobody anything.
    for (final rawPrinter in printers) {
      final printer =
          applyPrinterGroup ? _resolvePrinterWithGroup(rawPrinter) : rawPrinter;
      try {
        final logoBytes = await readLogoBytes(printer.storeLogoPath);

        if (!applyPrinterGroup) {
          // Order Receipts ignore Printer Group filtering and always print
          // every product in the order across both USB and LAN printers.
          final payload = _buildPrinterPayload(
            printer,
            receiptData,
            logoBytes: logoBytes,
            items: receiptData.items,
            voidedItems: receiptData.voidedItems,
          );
          await sendReceiptToPrinter(printer, payload);
          if (!printed.contains(printer.printerName)) {
            printed.add(printer.printerName);
          }
          continue;
        }

        final assignedGroups = printer.effectivePrinterGroups;
        if (assignedGroups.isEmpty) {
          // Default (no Printer Group): print all items without group header.
          final payload = _buildPrinterPayload(
            printer,
            receiptData,
            logoBytes: logoBytes,
            items: receiptData.items,
            voidedItems: receiptData.voidedItems,
          );
          await sendReceiptToPrinter(printer, payload);
          if (!printed.contains(printer.printerName)) {
            printed.add(printer.printerName);
          }
          continue;
        }

        // Single or multiple Printer Groups assigned: print a dedicated
        // Kitchen Receipt for each group that has matching items (or all items
        // when the group is unscoped), displaying the Printer Group name at
        // the top of each ticket.
        for (final group in assignedGroups) {
          final filteredItems =
              filterItemsForPrinterGroup(group, receiptData.items);
          final filteredVoided =
              filterItemsForPrinterGroup(group, receiptData.voidedItems);

          if (group.hasItemFilter &&
              filteredItems.isEmpty &&
              filteredVoided.isEmpty) {
            continue;
          }

          final groupHeader =
              group.name.trim().isNotEmpty ? group.name.trim() : null;
          final payload = _buildPrinterPayload(
            printer,
            receiptData,
            logoBytes: logoBytes,
            items: filteredItems,
            voidedItems: filteredVoided,
            printerGroupName: groupHeader,
          );
          await sendReceiptToPrinter(printer, payload);
          if (!printed.contains(printer.printerName)) {
            printed.add(printer.printerName);
          }
        }
      } catch (err) {
        failures.add('${printer.printerName}: ${_message(err)}');
      }
    }

    if (printed.isEmpty) {
      if (failures.isNotEmpty) {
        return PrintResult(
          success: false,
          error: 'Printing failed on ${failures.join('; ')}',
        );
      }
      return const PrintResult(
        success: true,
        printerName: 'None (no matching items for printer groups)',
      );
    }

    return PrintResult(
      success: true,
      printerName: printed.join(', '),
      // Carried even on success: the counter got its receipt, but somebody
      // still needs to know the pass printer did not answer.
      error: failures.isEmpty ? null : 'Printing failed on ${failures.join('; ')}',
    );
  }

  /// Test print for a document rather than for a printer.
  ///
  /// Sends the matching sample to every machine that document is switched on
  /// for, which is what proves the configuration and not just one cable. A
  /// document no printer takes says so instead of quietly printing anyway.
  Future<PrintResult> testPrintRole(ReceiptRole role) async {
    final printers = await printersForRole(role);
    final inbuiltActive = role == ReceiptRole.orderReceipt &&
        await InbuiltPrinterManager.instance.shouldPrintOrderReceipt();
    if (printers.isEmpty && !inbuiltActive) {
      return PrintResult(success: false, error: await describeRole(role));
    }

    final document = role == ReceiptRole.kitchenReceipt
        ? PrintDocument.kitchenTicket
        : PrintDocument.receipt;

    final failures = <String>[];
    var anySucceeded = false;
    if (inbuiltActive) {
      final res = await testPrintInbuilt();
      if (res.success) {
        anySucceeded = true;
      } else {
        failures.add(res.error ?? 'Built-in test print failed');
      }
    }

    for (final printer in printers) {
      final result = await testPrint(printer.id, document: document);
      if (result.success) {
        anySucceeded = true;
      } else {
        failures.add('${printer.printerName}: ${result.error ?? 'failed'}');
      }
    }

    if (!anySucceeded) {
      return PrintResult(success: false, error: failures.join('; '));
    }
    return PrintResult(
      success: true,
      error: failures.isEmpty ? null : failures.join('; '),
    );
  }

  /// Sends raw ESC/POS bytes (e.g. cash drawer kick, custom slips) to all active receipt printers.
  Future<PrintResult> sendRawBytes(
    Uint8List rawBytes, {
    ReceiptRole role = ReceiptRole.orderReceipt,
  }) async {
    final printers = await printersForRole(role);
    final targetPrinters = printers.isNotEmpty
        ? printers
        : (await list())
            .where((p) => p.isEnabled && !p.isUsbLabelPrinterMode)
            .toList();

    if (targetPrinters.isEmpty) {
      return const PrintResult(
        success: false,
        error: 'No active printer configured for receipt/drawer output.',
      );
    }

    final printed = <String>[];
    final failures = <String>[];

    for (final printer in targetPrinters) {
      try {
        await PrinterJobQueue.instance.enqueue(
          PrinterJobQueue.printerLogicalKey(printer),
          () async {
            if (printer.connectionType == 'lan') {
              await sendToLanPrinter(printer.ipAddress, printer.port, rawBytes);
            } else if (printer.connectionType == 'wifi') {
              await sendToWifiPrinter(printer.ipAddress, printer.port, rawBytes);
            } else if (printer.connectionType == 'bluetooth') {
              await sendRawToBluetooth(
                address: printer.bluetoothAddress ?? '',
                bytes: rawBytes,
              );
            } else {
              await sendRawToUsb(
                deviceName: printer.usbDeviceKey ?? printer.printerName,
                bytes: rawBytes,
              );
            }
          },
        );
        printed.add(printer.printerName);
      } catch (err) {
        failures.add('${printer.printerName}: ${_message(err)}');
      }
    }

    if (printed.isEmpty) {
      return PrintResult(
        success: false,
        error: 'Printing failed on ${failures.join('; ')}',
      );
    }

    return PrintResult(
      success: true,
      printerName: printed.join(', '),
      error: failures.isEmpty ? null : 'Failed on: ${failures.join('; ')}',
    );
  }

  /// Optional test hook to intercept dispatched report print buffers.
  @visibleForTesting
  static Future<void> Function(PrinterSettings printer, Uint8List buffer)?
      reportPrintDispatcherOverride;

  /// Sends raw ESC/POS report bytes to all active printers configured for report printing.
  ///
  /// Evaluates each printer's independent [printReports] toggle:
  /// - If [printReports] is enabled (1) and [isEnabled] is true, dispatches to that printer.
  /// - If [printReports] is disabled (0), skips that printer.
  /// - Multiple eligible LAN and USB printers will all receive the report.
  Future<PrintResult> sendReportRawBytes(
    Uint8List rawBytes, {
    String reportName = 'Report',
  }) async {
    final allPrinters = await list();
    final eligiblePrinters = allPrinters.where((p) {
      if (!p.isEnabled || p.isUsbLabelPrinterMode || !p.printReports) {
        return false;
      }
      if (p.connectionType == 'lan' || p.connectionType == 'wifi') {
        return p.ipAddress != null && p.ipAddress!.trim().isNotEmpty;
      }
      if (p.connectionType == 'bluetooth') {
        return p.bluetoothAddress != null &&
            p.bluetoothAddress!.trim().isNotEmpty;
      }
      return true; // USB printer with printReports == true
    }).toList();

    if (eligiblePrinters.isEmpty) {
      return PrintResult(
        success: false,
        error: 'No printer has report printing enabled. Please enable "Print Reports" in Printer Settings.',
      );
    }

    final printed = <String>[];
    final failures = <String>[];

    for (final printer in eligiblePrinters) {
      try {
        await PrinterJobQueue.instance.enqueue(
          PrinterJobQueue.printerLogicalKey(printer),
          () async {
            if (reportPrintDispatcherOverride != null) {
              await reportPrintDispatcherOverride!(printer, rawBytes);
            } else if (printer.connectionType == 'lan') {
              await sendToLanPrinter(printer.ipAddress, printer.port, rawBytes);
            } else if (printer.connectionType == 'wifi') {
              await sendToWifiPrinter(printer.ipAddress, printer.port, rawBytes);
            } else if (printer.connectionType == 'bluetooth') {
              await sendRawToBluetooth(
                address: printer.bluetoothAddress ?? '',
                bytes: rawBytes,
              );
            } else {
              await sendRawToUsb(
                deviceName: printer.usbDeviceKey ?? printer.printerName,
                bytes: rawBytes,
              );
            }
          },
        );
        printed.add(printer.printerName);
      } catch (err) {
        failures.add('${printer.printerName}: ${_message(err)}');
      }
    }

    if (printed.isEmpty) {
      return PrintResult(
        success: false,
        error: '$reportName printing failed on ${failures.join('; ')}',
      );
    }

    return PrintResult(
      success: true,
      printerName: printed.join(', '),
      error: failures.isEmpty ? null : 'Failed on: ${failures.join('; ')}',
    );
  }

  /// Dispatches a report to every eligible printer with `printReports == true`,
  /// building ESC/POS bytes separately for each printer's own [PrinterSettings.paperSize]
  /// (`mm58` gets `32`-col formatting; `mm80` gets `48`-col formatting).
  Future<PrintResult> sendReportPerPrinter({
    required Future<Uint8List> Function(PrinterSettings printer) buildBytes,
    String reportName = 'Report',
  }) async {
    final allPrinters = await list();
    final eligiblePrinters = allPrinters.where((p) {
      if (!p.isEnabled || p.isUsbLabelPrinterMode || !p.printReports) {
        return false;
      }
      if (p.connectionType == 'lan' || p.connectionType == 'wifi') {
        return p.ipAddress != null && p.ipAddress!.trim().isNotEmpty;
      }
      if (p.connectionType == 'bluetooth') {
        return p.bluetoothAddress != null &&
            p.bluetoothAddress!.trim().isNotEmpty;
      }
      return true;
    }).toList();

    if (eligiblePrinters.isEmpty) {
      return const PrintResult(
        success: false,
        error:
            'No printer has report printing enabled. Please enable "Print Reports" in Printer Settings.',
      );
    }

    final printed = <String>[];
    final failures = <String>[];

    for (final printer in eligiblePrinters) {
      try {
        final rawBytes = await buildBytes(printer);
        await PrinterJobQueue.instance.enqueue(
          PrinterJobQueue.printerLogicalKey(printer),
          () async {
            if (reportPrintDispatcherOverride != null) {
              await reportPrintDispatcherOverride!(printer, rawBytes);
            } else if (printer.connectionType == 'lan') {
              await sendToLanPrinter(printer.ipAddress, printer.port, rawBytes);
            } else if (printer.connectionType == 'wifi') {
              await sendToWifiPrinter(printer.ipAddress, printer.port, rawBytes);
            } else if (printer.connectionType == 'bluetooth') {
              await sendRawToBluetooth(
                address: printer.bluetoothAddress ?? '',
                bytes: rawBytes,
              );
            } else {
              await sendRawToUsb(
                deviceName: printer.usbDeviceKey ?? printer.printerName,
                bytes: rawBytes,
              );
            }
          },
        );
        printed.add(printer.printerName);
      } catch (err) {
        failures.add('${printer.printerName}: ${_message(err)}');
      }
    }

    if (printed.isEmpty) {
      return PrintResult(
        success: false,
        error: '$reportName printing failed on ${failures.join('; ')}',
      );
    }

    return PrintResult(
      success: true,
      printerName: printed.join(', '),
      error: failures.isEmpty ? null : 'Failed on: ${failures.join('; ')}',
    );
  }

  /// Directly sends a Smart Ordering QR Playcard to configured RPrinter(s).
  ///
  /// Prints the placard text and the QR code image / command directly to the thermal
  /// receipt printer without saving or downloading any file to the device.
  Future<PrintResult> printQrPlacard({
    required String title,
    required String subtitle,
    required String qrUrl,
    Uint8List? qrImageBytes,
    String? restaurantName,
    String? placardType,
    String? instructionText,
  }) async {
    // 1. Identify configured Order Receipt printers (including inbuilt thermal printer)
    final printers = await printersForRole(ReceiptRole.orderReceipt);
    final inbuiltActive =
        await InbuiltPrinterManager.instance.shouldPrintOrderReceipt();
    final targetPrinters = printers.isNotEmpty
        ? printers
        : (inbuiltActive
            ? const <PrinterSettings>[]
            : (await list())
                .where((p) => p.isEnabled && !p.isUsbLabelPrinterMode)
                .toList());

    if (targetPrinters.isEmpty && !inbuiltActive) {
      return const PrintResult(
        success: false,
        error: 'No active RPrinter configured. Please set up a printer under Settings > Printers.',
      );
    }

    final bizName = (restaurantName != null && restaurantName.trim().isNotEmpty)
        ? restaurantName.trim()
        : 'IQ Restaurant POS';

    final printed = <String>[];
    final failures = <String>[];

    if (inbuiltActive) {
      final inbuilt = InbuiltPrinterManager.instance.currentInfo;
      try {
        final buffer = await buildQrPlacardBuffer(
          businessName: bizName,
          title: title,
          subtitle: subtitle,
          qrUrl: qrUrl,
          qrImageBytes: qrImageBytes,
          paperSize: inbuilt.paperSize,
          placardType: placardType,
          instructionText: instructionText,
        );
        await InbuiltPrinterManager.instance.printRawEscPos(
          buffer,
          paperSize: inbuilt.paperSize,
        );
        printed.add(inbuilt.displayName);
      } catch (err) {
        failures.add('${inbuilt.displayName}: ${_message(err)}');
      }
    }

    for (final printer in targetPrinters) {
      try {
        final buffer = await buildQrPlacardBuffer(
          businessName: bizName,
          title: title,
          subtitle: subtitle,
          qrUrl: qrUrl,
          qrImageBytes: qrImageBytes,
          paperSize: printer.paperSize,
          placardType: placardType,
          instructionText: instructionText,
        );

        await PrinterJobQueue.instance.enqueue(
          PrinterJobQueue.printerLogicalKey(printer),
          () async {
            if (printer.connectionType == 'lan') {
              await sendToLanPrinter(printer.ipAddress, printer.port, buffer);
            } else if (printer.connectionType == 'wifi') {
              await sendToWifiPrinter(printer.ipAddress, printer.port, buffer);
            } else if (printer.connectionType == 'bluetooth') {
              await sendRawToBluetooth(
                address: printer.bluetoothAddress ?? '',
                bytes: buffer,
              );
            } else {
              await sendRawToUsb(
                deviceName: printer.usbDeviceKey ?? printer.printerName,
                bytes: buffer,
              );
            }
          },
        );
        printed.add(printer.printerName);
      } catch (err) {
        failures.add('${printer.printerName}: ${_message(err)}');
      }
    }

    if (printed.isEmpty) {
      return PrintResult(
        success: false,
        error: 'Printing failed: ${failures.join('; ')}',
      );
    }

    return PrintResult(
      success: true,
      printerName: printed.join(', '),
      error: failures.isEmpty ? null : 'Failed on: ${failures.join('; ')}',
    );
  }

  // ── SMALL PATH HELPERS (avoids a `path` package dependency) ───

  static String _message(Object err) {
    final text = err.toString();
    return text.startsWith('Exception: ') ? text.substring(11) : text;
  }

  static bool _isAbsolute(String p) {
    if (p.startsWith('/') || p.startsWith('\\')) return true;
    return p.length >= 3 &&
        p.substring(1, 3).replaceAll('/', '\\') == ':\\' &&
        RegExp(r'^[A-Za-z]$').hasMatch(p[0]);
  }

  static String _basename(String p) {
    final idx = p.lastIndexOf(RegExp(r'[\\/]'));
    return idx < 0 ? p : p.substring(idx + 1);
  }

  static String _extension(String p) {
    final base = _basename(p);
    final idx = base.lastIndexOf('.');
    return idx <= 0 ? '' : base.substring(idx);
  }
}
