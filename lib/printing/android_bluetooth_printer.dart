/// Dart half of `BluetoothPrinterChannel.kt` — paired Bluetooth Classic
/// (SPP / RFCOMM) thermal printers on Android.
library;

import 'package:flutter/services.dart';

const MethodChannel _methods = MethodChannel('pos/bluetooth_printer');

/// A Bluetooth device paired with the Android device.
class AndroidBluetoothPrinter {
  final String address;
  final String displayName;
  final bool isLikelyPrinter;

  const AndroidBluetoothPrinter({
    required this.address,
    required this.displayName,
    this.isLikelyPrinter = false,
  });
}

/// Checks whether runtime Bluetooth permissions are granted (always true on API < 31).
Future<bool> hasAndroidBluetoothPermission() async {
  try {
    return (await _methods.invokeMethod<bool>('hasPermission')) ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Requests Bluetooth permissions via Android runtime prompt on API 31+.
Future<bool> requestAndroidBluetoothPermission() async {
  try {
    return (await _methods.invokeMethod<bool>('requestPermission')) ?? false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Lists all paired Bluetooth devices, sorting likely thermal printers first.
///
/// Returns `{ 'devices': List<AndroidBluetoothPrinter>, 'error': String? }` so
/// the UI can distinguish "Bluetooth off / permission denied" from "none paired".
Future<({List<AndroidBluetoothPrinter> devices, String? error})>
    listAndroidBluetoothPrinters() async {
  try {
    final raw = await _methods.invokeListMethod<Map<dynamic, dynamic>>('list');
    if (raw == null) {
      return (devices: const <AndroidBluetoothPrinter>[], error: null);
    }
    final devices = raw
        .map((row) => AndroidBluetoothPrinter(
              address: (row['address']?.toString() ?? '').trim(),
              displayName:
                  (row['name']?.toString() ?? '').trim().isNotEmpty
                      ? row['name'].toString().trim()
                      : (row['address']?.toString() ?? 'Bluetooth printer'),
              isLikelyPrinter: row['isPrinter'] == true,
            ))
        .where((p) => p.address.isNotEmpty)
        .toList();
    return (devices: devices, error: null);
  } on PlatformException catch (e) {
    return (
      devices: const <AndroidBluetoothPrinter>[],
      error: e.message ?? 'Unable to list Bluetooth devices.',
    );
  } on MissingPluginException {
    return (
      devices: const <AndroidBluetoothPrinter>[],
      error: null,
    );
  }
}

/// Sends a built ESC/POS buffer to the paired Bluetooth printer at [address].
Future<void> printViaAndroidBluetooth({
  required String address,
  required Uint8List bytes,
}) async {
  try {
    await _methods.invokeMethod<bool>('write', {
      'address': address,
      'bytes': bytes,
    });
  } on PlatformException catch (err) {
    throw Exception(err.message ?? 'Bluetooth printing failed.');
  } on MissingPluginException {
    throw Exception('Bluetooth printing is not available on this device.');
  }
}
