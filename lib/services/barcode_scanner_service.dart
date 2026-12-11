import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform, Process;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/barcode_scanner_model.dart';

// ══════════════════════════════════════════════════════
//  BARCODE SCANNER SERVICE
//
//  One scanner pipeline for the whole POS.
//
//      USB scanner ──────────┐
//                            ├──▶ BarcodeScannerService ──▶ scan event
//      Bluetooth scanner ────┘         (this file)              │
//      (via USB BT dongle)                                      ▼
//                                                    Settings / Dine-In / Quick Sale
//
//  Every scanner the POS supports is a *keyboard-wedge* device: plugged in over
//  USB, or paired over the machine's USB Bluetooth dongle, it presents itself
//  to the operating system as a keyboard and "types" the barcode followed by
//  Enter. That is why there is one input path here and not two — the two
//  connection types differ in how the device is discovered and named, not in
//  how the digits arrive.
//
//  Which also means the *selected* scanner cannot filter the keystrokes: the OS
//  merges every keyboard into one stream and does not say which device a key
//  came from. Selection therefore decides what a scan is *labelled* with, and
//  which device's connection state the screen reports — not whether a scan is
//  accepted. Refusing scans from an unselected gun would only ever break a till
//  mid-service, which is the opposite of what the setting is for.
// ══════════════════════════════════════════════════════

class BarcodeScannerService extends ChangeNotifier {
  BarcodeScannerService._();
  static final BarcodeScannerService instance = BarcodeScannerService._();

  static const String _prefsSelectedKey = 'barcode_scanner_selected_device';

  // ── Timing thresholds ───────────────────────────────
  //
  // A scanner emits its whole barcode in a few milliseconds per character; a
  // person types at 80 ms per character at the very fastest. The gap between
  // those two is what separates a scan from someone typing into a search box.

  /// Longest gap between two characters that still counts as one scan.
  ///
  /// Generous enough for a Bluetooth gun with a busy radio link, still far
  /// under human typing speed.
  static const Duration interCharacterGap = Duration(milliseconds: 120);

  /// How long to wait after the last character before accepting a barcode that
  /// arrived with no Enter suffix. Some scanners ship configured that way.
  static const Duration suffixlessFlushDelay = Duration(milliseconds: 250);

  /// Shortest accepted barcode when the scanner sent a terminator. A terminator
  /// is strong evidence on its own, so this only rules out stray keypresses.
  static const int minLengthWithTerminator = 4;

  /// Shortest accepted barcode with no terminator. Higher, because here the
  /// only evidence is typing speed, and guessing wrong costs a spurious
  /// "Product Not Found" in front of a customer.
  ///
  /// Six rather than the eight an EAN would justify: a barcode carries the
  /// product's SKU now, and a SKU is whatever the shop decided — `COKE500` is
  /// seven characters and entirely ordinary. Refusing below eight would have
  /// made short-SKU products unscannable on any scanner shipped without a
  /// suffix.
  static const int minLengthWithoutTerminator = 6;

  /// How often the device list is re-read while the Scanner screen is open.
  static const Duration devicePollInterval = Duration(seconds: 5);

  // ── State ───────────────────────────────────────────

  final StreamController<BarcodeScanEvent> _scans =
      StreamController<BarcodeScanEvent>.broadcast();

  /// Every completed scan, from either connection type.
  ///
  /// Broadcast, so the Scanner settings screen and an open cart can both listen
  /// at once without either having to know the other exists.
  Stream<BarcodeScanEvent> get scans => _scans.stream;

  List<ScannerDevice> _devices = const [];
  List<ScannerDevice> get devices => List.unmodifiable(_devices);

  ScannerDevice? _selected;

  /// The scanner this till is set up to use, or null when none has been picked.
  ScannerDevice? get selectedDevice => _selected;

  bool _isScanning = false;
  bool _started = false;
  bool _refreshing = false;
  int _refreshEpoch = 0;
  Timer? _pollTimer;

  /// Number of screens currently watching the device list. Polling runs only
  /// while at least one is — shelling out to PowerShell every five seconds for
  /// a screen nobody is looking at is pure battery and CPU.
  int _watchers = 0;

  // Keystroke assembly.
  final StringBuffer _buffer = StringBuffer();
  DateTime? _lastCharAt;
  Timer? _flushTimer;

  /// True between the first character of a scan and its terminator. Screens use
  /// it for the "scanning…" hint; it is never a gate on anything.
  bool get isScanning => _isScanning;

  // ── Lifecycle ───────────────────────────────────────

  /// Begins listening for scans and restores the stored device selection.
  ///
  /// Called once the POS shell is up rather than from `main()`: the keyboard
  /// handler installed here would otherwise be live over the login screen,
  /// where every keystroke belongs to a password field.
  ///
  /// Deliberately does not enumerate devices. Discovery shells out to
  /// PowerShell, and nothing about receiving a scan depends on it — the label
  /// a scan carries comes from the restored selection. The device list is read
  /// by the one screen that displays it, which refreshes on open.
  ///
  /// Idempotent — a second call does nothing.
  Future<void> start() async {
    if (_started) return;
    _started = true;

    HardwareKeyboard.instance.addHandler(_handleKey);

    await _restoreSelection();
  }

  /// Stops listening. Called on sign-out, so the next user's login screen is
  /// not being read by a scanner handler.
  Future<void> stop() async {
    if (!_started) return;
    _started = false;

    HardwareKeyboard.instance.removeHandler(_handleKey);
    _flushTimer?.cancel();
    _pollTimer?.cancel();
    _pollTimer = null;
    _watchers = 0;
    _refreshEpoch++;
    _refreshing = false;
    _resetBuffer();
  }

  @override
  void dispose() {
    // The singleton outlives every screen, so this only runs in tests. Order
    // matters: drop the OS hook before closing the stream it feeds.
    HardwareKeyboard.instance.removeHandler(_handleKey);
    _flushTimer?.cancel();
    _pollTimer?.cancel();
    _scans.close();
    super.dispose();
  }

  // ── Device polling ──────────────────────────────────

  /// Starts re-reading the device list on a timer, for as long as the caller
  /// stays subscribed. Every call must be paired with [stopWatchingDevices].
  void startWatchingDevices() {
    _watchers++;
    if (_pollTimer != null) return;
    _pollTimer = Timer.periodic(devicePollInterval, (_) => refreshDevices());
  }

  void stopWatchingDevices() {
    if (_watchers > 0) _watchers--;
    if (_watchers > 0) return;
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  // ── Selection ───────────────────────────────────────

  /// Makes [device] the active scanner. Passing null clears the selection.
  ///
  /// Only one can be active, so this replaces rather than adds.
  Future<void> selectDevice(ScannerDevice? device) async {
    _selected = device;
    notifyListeners();

    final prefs = await SharedPreferences.getInstance();
    if (device == null) {
      await prefs.remove(_prefsSelectedKey);
    } else {
      await prefs.setString(_prefsSelectedKey, jsonEncode(device.toJson()));
    }
  }

  Future<void> _restoreSelection() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsSelectedKey);
      if (raw == null || raw.isEmpty) return;

      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      _selected = ScannerDevice.fromJson(Map<String, dynamic>.from(decoded));
      notifyListeners();
    } catch (_) {
      // A corrupt entry means "no scanner picked", which is the state a fresh
      // install is in and is fully recoverable from the screen.
    }
  }

  // ── Device discovery ────────────────────────────────

  /// Overridable hardware discovery hook for deterministic unit & widget tests.
  @visibleForTesting
  Future<List<ScannerDevice>> Function()? detectDevicesOverride;

  /// Clears in-memory discovered/selected device state in unit tests.
  @visibleForTesting
  void resetDevicesForTesting() {
    _refreshEpoch++;
    _refreshing = false;
    _devices = const [];
    _selected = null;
    detectDevicesOverride = null;
    notifyListeners();
  }

  /// Normalizes a scanner's hardware identity so composite HID interfaces or
  /// USB port/bus changes across reconnects map to the same physical device.
  static String canonicalDeviceKey(ScannerDevice device) {
    final upperId = device.id.toUpperCase();
    final vid = _vidPattern.firstMatch(upperId)?.group(1);
    final pid = _pidPattern.firstMatch(upperId)?.group(1);
    final macMatch =
        RegExp(r'(?:[0-9A-F]{2}[:-]){5}[0-9A-F]{2}').firstMatch(upperId);
    final normalizedName = device.name.trim().toLowerCase();

    if (vid != null && pid != null) {
      return '${device.connectionType.name}|$vid:$pid|$normalizedName';
    }
    if (macMatch != null) {
      return '${device.connectionType.name}|mac:${macMatch.group(0)}';
    }
    if (normalizedName.isNotEmpty) {
      return '${device.connectionType.name}|name:$normalizedName';
    }
    return '${device.connectionType.name}|id:${device.id.trim().toLowerCase()}';
  }

  /// Filters to connected scanners only and removes duplicate entries for the
  /// same physical device.
  static List<ScannerDevice> deduplicateConnectedDevices(
    List<ScannerDevice> raw,
  ) {
    final connected = <ScannerDevice>[];
    final seenKeys = <String>{};
    for (final device in raw) {
      if (!device.isConnected) continue;
      if (seenKeys.add(canonicalDeviceKey(device))) {
        connected.add(device);
      }
    }
    return connected;
  }

  /// Re-reads the scanners the operating system currently has.
  ///
  /// Displays only connected scanners and deduplicates entries across
  /// interfaces or reconnects. When a previously selected scanner disconnects
  /// and reconnects, its existing selection record is updated cleanly without
  /// keeping stale disconnected or duplicate entries in [devices].
  Future<void> refreshDevices() async {
    if (_refreshing) return;
    _refreshing = true;
    final epoch = ++_refreshEpoch;
    try {
      final rawDetected = detectDevicesOverride != null
          ? await detectDevicesOverride!()
          : await _detectDevices();

      if (epoch != _refreshEpoch) return;

      final connected = deduplicateConnectedDevices(rawDetected);

      final selected = _selected;
      var selectedChanged = false;
      if (selected != null) {
        final selectedKey = canonicalDeviceKey(selected);
        final live = connected.where((d) => d.id == selected.id).firstOrNull ??
            connected
                .where((d) => canonicalDeviceKey(d) == selectedKey)
                .firstOrNull;
        if (live == null) {
          final disconnected = selected.asDisconnected();
          selectedChanged = _selected != disconnected || selected.isConnected;
          _selected = disconnected;
        } else {
          final idChanged = live.id != selected.id;
          selectedChanged = _selected != live || !selected.isConnected;
          _selected = live;
          if (idChanged) {
            try {
              final prefs = await SharedPreferences.getInstance();
              if (epoch != _refreshEpoch) return;
              await prefs.setString(
                  _prefsSelectedKey, jsonEncode(live.toJson()));
            } catch (_) {}
          }
        }
      }

      if (epoch != _refreshEpoch) return;

      if (!listEquals(connected, _devices) || selectedChanged) {
        _devices = connected;
        notifyListeners();
      }
    } finally {
      if (epoch == _refreshEpoch) {
        _refreshing = false;
      }
    }
  }

  /// Enumerates candidate scanners from the OS.
  ///
  /// Two implementations, because the two platforms expose nothing in common.
  /// Windows has one PnP list covering both connection types; Android has
  /// separate USB and Bluetooth APIs and needs a runtime permission for the
  /// second, so that half lives in `ScannerChannel.kt`.
  ///
  /// Any other platform returns nothing, which shows the screen's "no scanners
  /// detected" note. Scanning itself still works there — the keystrokes arrive
  /// regardless of whether the app can enumerate the device that sent them.
  Future<List<ScannerDevice>> _detectDevices() async {
    if (kIsWeb) return const [];
    if (Platform.isAndroid) return _detectAndroidDevices();
    if (!Platform.isWindows) return const [];

    try {
      final result = await Process.run(
        'powershell.exe',
        [
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          // -PresentOnly would hide a paired Bluetooth scanner that has gone to
          // sleep, and that device is exactly the one the status column exists
          // to report. Status is read instead, so it shows as Disconnected.
          'Get-PnpDevice -Class Keyboard -ErrorAction SilentlyContinue | '
              'Select-Object InstanceId, FriendlyName, Status | '
              'ConvertTo-Json -Compress',
        ],
        runInShell: false,
      );

      if (result.exitCode != 0) return const [];
      final out = (result.stdout ?? '').toString().trim();
      if (out.isEmpty) return const [];

      final decoded = jsonDecode(out);
      // A single device comes back as an object, not a one-element array.
      final rows = decoded is List ? decoded : [decoded];

      final devices = <ScannerDevice>[];
      final seen = <String>{};

      for (final row in rows) {
        if (row is! Map) continue;
        final instanceId = row['InstanceId']?.toString() ?? '';
        if (instanceId.isEmpty) continue;

        final connection = _connectionTypeFor(instanceId);
        if (connection == null) continue;
        if (!seen.add(instanceId)) continue;

        devices.add(ScannerDevice(
          id: instanceId,
          name: _displayNameFor(
            row['FriendlyName']?.toString(),
            instanceId,
            connection,
          ),
          connectionType: connection,
          // "OK" is the only Windows PnP status that means the device is
          // present and working. "Unknown" is what a sleeping Bluetooth
          // scanner reports, and "Error"/"Degraded" a half-attached USB one.
          isConnected: (row['Status']?.toString() ?? '').toUpperCase() == 'OK',
        ));
      }

      // Recognised scanners first, then anything else, each group alphabetical
      // — so on a till where the only USB keyboard *is* the gun, it is the row
      // the operator's eye lands on.
      devices.sort((a, b) {
        final aKnown = _isRecognisedScanner(a.name, a.id) ? 0 : 1;
        final bKnown = _isRecognisedScanner(b.name, b.id) ? 0 : 1;
        if (aKnown != bKnown) return aKnown - bKnown;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });

      return devices;
    } catch (_) {
      // PowerShell missing, blocked by policy, or slow to the point of
      // throwing. An empty list is the honest answer and the screen says so.
      return const [];
    }
  }

  // ── Android discovery ───────────────────────────────

  /// Channel into `ScannerChannel.kt`.
  static const MethodChannel _androidChannel =
      MethodChannel('pos/barcode_scanner');

  /// True once the Bluetooth permission has been asked for and refused.
  ///
  /// Surfaced so the screen can explain why the Bluetooth half of the list is
  /// empty — without it, a paired scanner that the app is not allowed to see
  /// is indistinguishable from no scanner at all.
  bool _bluetoothPermissionDenied = false;
  bool get bluetoothPermissionDenied => _bluetoothPermissionDenied;

  /// Asks for the Bluetooth permissions Android 12+ needs to list paired
  /// scanners, then re-reads the device list.
  ///
  /// Called when the Barcode Scanner screen opens rather than at launch, so
  /// the prompt arrives next to a reason the operator can see. A no-op on
  /// every other platform and on Android 11 and below, where the permission is
  /// granted at install time.
  ///
  /// Scanning does not depend on this. A scanner types its barcode in as
  /// keystrokes whatever the app is allowed to enumerate, so a refused prompt
  /// costs the device *list*, not the ability to scan.
  Future<bool> ensureScannerPermissions() async {
    if (kIsWeb || !Platform.isAndroid) return true;

    try {
      final granted =
          await _androidChannel.invokeMethod<bool>('requestPermissions') ??
              false;
      if (_bluetoothPermissionDenied != !granted) {
        _bluetoothPermissionDenied = !granted;
        notifyListeners();
      }
      if (granted) await refreshDevices();
      return granted;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      // An older host build without the channel. The USB half still works.
      return false;
    }
  }

  Future<List<ScannerDevice>> _detectAndroidDevices() async {
    try {
      final rows =
          await _androidChannel.invokeListMethod<dynamic>('listScanners');
      if (rows == null) return const [];

      final devices = <ScannerDevice>[];
      for (final row in rows) {
        if (row is! Map) continue;
        final id = row['id']?.toString() ?? '';
        if (id.isEmpty) continue;

        devices.add(ScannerDevice(
          id: id,
          name: row['name']?.toString() ?? 'Barcode Scanner',
          connectionType: ScannerConnectionTypeInfo.fromStorage(
            row['connection_type']?.toString(),
          ),
          isConnected: row['is_connected'] == true,
        ));
      }

      devices.sort((a, b) {
        final aKnown = _isRecognisedScanner(a.name, a.id) ? 0 : 1;
        final bKnown = _isRecognisedScanner(b.name, b.id) ? 0 : 1;
        if (aKnown != bKnown) return aKnown - bKnown;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      return devices;
    } on PlatformException {
      return const [];
    } on MissingPluginException {
      return const [];
    }
  }

  /// Which of the two supported connection types an instance id describes, or
  /// null for a device that is neither.
  ///
  /// The null cases matter: `ACPI\` and `ROOT\` are the laptop's own built-in
  /// keyboard and Windows' synthetic terminal-services keyboard. Neither can
  /// ever be a scanner, and listing them would bury the real device.
  static ScannerConnectionType? _connectionTypeFor(String instanceId) {
    final id = instanceId.toUpperCase();
    if (id.startsWith('BTHENUM') ||
        id.startsWith('BTHLE') ||
        id.startsWith('BTH\\')) {
      return ScannerConnectionType.bluetooth;
    }
    if (id.startsWith('USB\\') || id.startsWith('HID\\')) {
      // A Bluetooth HID scanner is often re-enumerated under HID\ with the
      // dongle's transport in the id rather than at the front of it.
      if (id.contains('BTHENUM') || id.contains('BTHLE')) {
        return ScannerConnectionType.bluetooth;
      }
      return ScannerConnectionType.usb;
    }
    return null;
  }

  /// USB vendor ids of the scanner makers seen most often on a POS counter.
  ///
  /// Needed because most guns enumerate under the generic name "HID Keyboard
  /// Device": without this, a till with two of them shows two identical rows
  /// and there is no way to tell which is which.
  static const Map<String, String> _knownVendors = {
    '0C2E': 'Honeywell',
    '05E0': 'Symbol/Zebra',
    '0536': 'Honeywell/HHP',
    '05F9': 'Datalogic',
    '1EAB': 'Newland',
    '1A86': 'Netum',
    '2DD6': 'Inateck',
    '24EA': 'Tera',
    '0483': 'Zebra',
    '1D6B': 'Generic HID',
  };

  static final RegExp _vidPattern = RegExp(r'VID_([0-9A-F]{4})');
  static final RegExp _pidPattern = RegExp(r'PID_([0-9A-F]{4})');

  /// Best available human name for a device.
  ///
  /// A generic Windows name is replaced by the vendor's, so the row reads
  /// "Honeywell Scanner" instead of a third "HID Keyboard Device".
  static String _displayNameFor(
    String? friendlyName,
    String instanceId,
    ScannerConnectionType connection,
  ) {
    final name = (friendlyName ?? '').trim();
    final vendor = _vendorFor(instanceId);

    final isGeneric = name.isEmpty ||
        name.toLowerCase() == 'hid keyboard device' ||
        name.toLowerCase() == 'keyboard device' ||
        name.toLowerCase().startsWith('usb input device');

    if (!isGeneric) return name;
    if (vendor != null) return '$vendor Scanner';
    return connection == ScannerConnectionType.bluetooth
        ? 'Bluetooth Barcode Scanner'
        : 'USB Barcode Scanner';
  }

  static String? _vendorFor(String instanceId) {
    final match = _vidPattern.firstMatch(instanceId.toUpperCase());
    if (match == null) return null;
    return _knownVendors[match.group(1)];
  }

  /// The `VID_xxxx PID_xxxx` pair, shown under the device name so two identical
  /// scanners on one till can be told apart.
  static String? hardwareIdFor(String instanceId) {
    final upper = instanceId.toUpperCase();
    final vid = _vidPattern.firstMatch(upper)?.group(1);
    final pid = _pidPattern.firstMatch(upper)?.group(1);
    if (vid == null) return null;
    return pid == null ? 'VID $vid' : 'VID $vid · PID $pid';
  }

  static bool _isRecognisedScanner(String name, String instanceId) {
    final lower = name.toLowerCase();
    if (lower.contains('scanner') || lower.contains('barcode')) return true;
    return _vendorFor(instanceId) != null;
  }

  // ── Keystroke capture ───────────────────────────────

  /// Reads the keyboard stream and turns bursts of fast keystrokes into scans.
  ///
  /// Returns true only to *swallow* a keystroke. The rule is deliberately
  /// narrow: characters are swallowed while a scan is in flight and no text
  /// field has focus, so a barcode cannot fire keyboard shortcuts across the
  /// app. When a text field does have focus, nothing is swallowed at all — the
  /// alternative is eating the cashier's typing on the guess that it might turn
  /// out to be a scan, and that guess is wrong often enough to lose real work.
  bool _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent) return false;

    final key = event.logicalKey;
    final isTerminator = key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.tab;

    if (isTerminator) {
      if (_buffer.isEmpty) return false;
      final swallow = _isScanning && !_isTextInputFocused;
      _flush(hadTerminator: true);
      return swallow;
    }

    // Space is left alone entirely — not buffered, and never swallowed.
    // Flutter activates a focused button on Space, and retail symbologies
    // (EAN, UPC, Code 39, numeric Code 128) do not contain one, so swallowing
    // it would break keyboard use of the app to guard against a barcode that
    // cannot occur.
    if (key == LogicalKeyboardKey.space) return false;

    final character = event.character;
    if (character == null || character.isEmpty) return false;
    // Control characters carry no barcode data, and letting them into the
    // buffer would corrupt a scan that is otherwise fine.
    if (character.codeUnitAt(0) < 32) return false;

    final now = DateTime.now();
    final last = _lastCharAt;

    // A gap wider than a scanner can produce means whatever is in the buffer
    // belonged to a different burst. Start again rather than splicing a stale
    // fragment onto the front of a real barcode.
    if (last != null && now.difference(last) > interCharacterGap) {
      _resetBuffer();
    }

    _buffer.write(character);
    _lastCharAt = now;

    if (!_isScanning) {
      _isScanning = true;
      notifyListeners();
    }

    // Restarted on every character: the timer only fires once the burst has
    // actually stopped, which is what makes a suffix-less scanner work.
    _flushTimer?.cancel();
    _flushTimer = Timer(suffixlessFlushDelay, () => _flush(hadTerminator: false));

    return !_isTextInputFocused;
  }

  /// Completes the buffered scan, if what was collected can be one.
  void _flush({required bool hadTerminator}) {
    _flushTimer?.cancel();
    _flushTimer = null;

    final raw = _buffer.toString().trim();
    _resetBuffer();

    final minLength =
        hadTerminator ? minLengthWithTerminator : minLengthWithoutTerminator;
    if (raw.length < minLength) return;

    final device = _selected;
    _scans.add(BarcodeScanEvent(
      barcode: raw,
      scannerName: device?.name ?? 'Keyboard-wedge scanner',
      connectionType: device?.connectionType,
    ));
  }

  void _resetBuffer() {
    _buffer.clear();
    _lastCharAt = null;
    if (_isScanning) {
      _isScanning = false;
      notifyListeners();
    }
  }

  /// Whether the keystroke about to be handled is landing in a text field.
  ///
  /// Checked against the focused element rather than tracked by the screens,
  /// because the answer changes with every tap and only the focus tree knows.
  bool get _isTextInputFocused {
    final context = FocusManager.instance.primaryFocus?.context;
    if (context == null) return false;
    if (context.widget is EditableText) return true;
    return context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  // ── Test / manual entry ─────────────────────────────

  /// Publishes a barcode as though a scanner had read it.
  ///
  /// Used by the Scanner settings screen's manual-entry box, so the whole
  /// pipeline below this service — lookup, product display, cart behaviour —
  /// can be exercised on a machine with no scanner attached.
  void emitScan(String barcode) {
    final trimmed = barcode.trim();
    if (trimmed.isEmpty) return;

    final device = _selected;
    _scans.add(BarcodeScanEvent(
      barcode: trimmed,
      scannerName: device?.name ?? 'Manual entry',
      connectionType: device?.connectionType,
    ));
  }
}

extension _FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
