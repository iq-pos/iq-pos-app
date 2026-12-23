import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stable physical device identity sent during terminal pairing validation.
class DeviceIdentity {
  final String deviceId;
  final String deviceName;

  const DeviceIdentity({
    required this.deviceId,
    required this.deviceName,
  });
}

/// Resolves a stable `device_id` and human-readable `device_name` without
/// introducing extra third-party native plugins into the Android/Windows builds.
///
/// - Android: reads `Settings.Secure.ANDROID_ID` and `Build.MANUFACTURER/MODEL`
///   via the app-local `DeviceIdentityChannel`.
/// - Windows/Desktop: uses `Platform.localHostname` for display name plus a
///   permanently persisted ID stored in SharedPreferences.
class DeviceIdentityService {
  DeviceIdentityService._();
  static final DeviceIdentityService instance = DeviceIdentityService._();

  static const MethodChannel _channel =
      MethodChannel('com.example.flutter_frontend/device_identity');

  static const String _prefDeviceId = 'paired_physical_device_id';
  static const String _prefDeviceName = 'paired_physical_device_name';

  DeviceIdentity? _cached;

  /// Optional test hook so widget/unit tests can simulate multiple devices.
  @visibleForTesting
  DeviceIdentity? overrideIdentity;

  @visibleForTesting
  void resetCacheForTests() {
    _cached = null;
    overrideIdentity = null;
  }

  Future<DeviceIdentity> getDeviceIdentity() async {
    final testOverride = overrideIdentity;
    if (testOverride != null) return testOverride;
    if (_cached != null) return _cached!;

    final prefs = await SharedPreferences.getInstance();
    String? id = prefs.getString(_prefDeviceId)?.trim();
    String? name = prefs.getString(_prefDeviceName)?.trim();

    if (!kIsWeb && Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
          'getDeviceInfo',
        );
        final nativeId = raw?['device_id']?.toString().trim() ?? '';
        final nativeName = raw?['device_name']?.toString().trim() ?? '';
        if (nativeId.isNotEmpty) {
          id = nativeId;
        }
        if (nativeName.isNotEmpty) {
          name = nativeName;
        }
      } catch (_) {
        // Fall back to persisted UUID below if channel is unavailable (e.g. tests).
      }
    }

    if (name == null || name.isEmpty) {
      if (!kIsWeb) {
        try {
          final host = Platform.localHostname.trim();
          if (host.isNotEmpty) {
            name = host;
          }
        } catch (_) {}
      }
      if (name == null || name.isEmpty) {
        name = (!kIsWeb && Platform.isWindows)
            ? 'Windows POS'
            : (!kIsWeb && Platform.isAndroid ? 'Android POS' : 'POS Device');
      }
    }

    if (id == null || id.isEmpty) {
      final prefix = !kIsWeb && Platform.isWindows
          ? 'win'
          : (!kIsWeb && Platform.isAndroid ? 'android' : 'pos');
      final safeHost = name
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
          .replaceAll(RegExp(r'^-+|-+$'), '');
      final hostPart = safeHost.isEmpty
          ? 'device'
          : (safeHost.length > 24 ? safeHost.substring(0, 24) : safeHost);
      id = '$prefix-$hostPart-${_generateHexToken(12)}';
    }

    await prefs.setString(_prefDeviceId, id);
    await prefs.setString(_prefDeviceName, name);

    _cached = DeviceIdentity(deviceId: id, deviceName: name);
    return _cached!;
  }

  String _generateHexToken(int byteLength) {
    final rng = Random.secure();
    final bytes = List<int>.generate(byteLength, (_) => rng.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }
}
