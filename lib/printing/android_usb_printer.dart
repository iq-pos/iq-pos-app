/// Dart half of `UsbPrinterChannel.kt` — a USB printer plugged straight into
/// the Android device.
///
/// Android has no print spooler to hand a receipt to, so where the Windows
/// build enumerates OS-installed printers and pushes bytes through winspool,
/// here the app is the driver: it enumerates the USB bus itself, holds the
/// runtime permission, and writes ESC/POS out the bulk endpoint.
library;

import 'package:flutter/services.dart';

const MethodChannel _methods = MethodChannel('pos/usb_printer');
const EventChannel _events = EventChannel('pos/usb_printer/events');

/// A printer currently attached to the device's USB port.
class AndroidUsbPrinter {
  /// Stable identity — `usb:<vendor>:<product>`, saved as the printer name.
  ///
  /// Not the Android device id, which is handed out afresh on every replug: a
  /// printer configured today has to still resolve tomorrow.
  final String deviceKey;

  /// Manufacturer and product as reported by the device, for the picker.
  final String displayName;

  /// Whether the user has already granted USB access to this device.
  final bool hasPermission;

  const AndroidUsbPrinter({
    required this.deviceKey,
    required this.displayName,
    required this.hasPermission,
  });
}

/// Every attached printer, newest enumeration each call.
///
/// Returns an empty list rather than throwing when the channel is missing —
/// that is the ordinary case on any non-Android build.
Future<List<AndroidUsbPrinter>> listAndroidUsbPrinters() async {
  try {
    final raw = await _methods.invokeListMethod<Map<dynamic, dynamic>>('list');
    if (raw == null) return const [];
    return raw
        .map((row) => AndroidUsbPrinter(
              deviceKey: row['deviceKey'] as String? ?? '',
              displayName: row['displayName'] as String? ?? 'USB printer',
              hasPermission: row['hasPermission'] == true,
            ))
        .where((p) => p.deviceKey.isNotEmpty)
        .toList();
  } on PlatformException {
    return const [];
  } on MissingPluginException {
    return const [];
  }
}

/// Asks for USB access to [deviceKey], showing the system dialog if needed.
///
/// Called before saving a printer so the permission prompt lands while the
/// operator is on the Printers screen, rather than in the middle of a sale.
Future<bool> requestAndroidUsbPermission(String deviceKey) async {
  try {
    final granted = await _methods.invokeMethod<bool>(
      'requestPermission',
      {'deviceKey': deviceKey},
    );
    return granted ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Sends a built ESC/POS buffer to the attached printer.
///
/// Throws with the platform's message on failure — the printer being
/// unplugged, permission refused, or another app holding the interface — so
/// the caller reports the same way it does for a LAN socket error.
Future<void> printViaAndroidUsb({
  required String deviceKey,
  required Uint8List bytes,
}) async {
  try {
    await _methods.invokeMethod<bool>('write', {
      'deviceKey': deviceKey,
      'bytes': bytes,
    });
  } on PlatformException catch (err) {
    throw Exception(err.message ?? 'USB printing failed.');
  } on MissingPluginException {
    throw Exception('USB printing is not available on this device.');
  }
}

Stream<String>? _hotplug;

/// Fires whenever a USB device is attached or detached.
///
/// Lets the Printers screen re-enumerate the moment a cable moves instead of
/// polling — hardware that can appear at any time has to be noticed when it
/// does, not on the next visit to the screen.
///
/// One stream is shared by every caller. `receiveBroadcastStream` opens a fresh
/// platform subscription per call, and the native side keeps a single sink, so
/// two independent listeners would leave one of them silently unsubscribed and
/// a broadcast receiver behind on the other.
Stream<String> androidUsbHotplug() {
  return _hotplug ??= _events
      .receiveBroadcastStream()
      .map((event) => event?.toString() ?? '')
      .handleError((_) {}); // No channel (non-Android): stay quiet.
}
