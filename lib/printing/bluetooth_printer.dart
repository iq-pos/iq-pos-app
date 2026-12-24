import 'dart:io';
import 'dart:typed_data';

import '../models/receipt_model.dart';
import 'android_bluetooth_printer.dart';
import 'esc_pos.dart';
import 'printer_job_queue.dart';

/// Sends a receipt to a paired Bluetooth thermal printer (SPP / RFCOMM).
///
/// Mirrors `usb_printer.dart` identically: builds the ESC/POS buffer using the
/// shared [buildReceiptBuffer] pipeline and delegates transport to
/// [sendRawToBluetooth], serialized via [PrinterJobQueue].
Future<void> printViaBluetooth({
  required String address,
  required ReceiptData receipt,
}) async {
  Uint8List buffer;
  try {
    buffer = await buildReceiptBuffer(receipt);
  } catch (err) {
    throw Exception('Failed to build ESC/POS buffer: $err');
  }

  await sendRawToBluetooth(address: address, bytes: buffer);
}

/// Sends an already-built ESC/POS buffer to a paired Bluetooth printer.
Future<void> sendRawToBluetooth({
  required String address,
  required Uint8List bytes,
}) {
  return PrinterJobQueue.instance.enqueue(
    PrinterJobQueue.bluetoothTransportKey(address),
    () => _sendRawToBluetoothDirect(address: address, bytes: bytes),
  );
}

Future<void> _sendRawToBluetoothDirect({
  required String address,
  required Uint8List bytes,
}) async {
  final cleanAddress = address.trim();
  if (cleanAddress.isEmpty) {
    throw Exception('Bluetooth printer MAC address is missing.');
  }

  if (Platform.isAndroid) {
    await printViaAndroidBluetooth(address: cleanAddress, bytes: bytes);
    return;
  }

  throw Exception(
    'Direct Bluetooth printing (SPP) is supported on Android devices. '
    'On Windows, pair the printer in Windows Settings and add it as a '
    'USB/spooler printer, or use a Wi-Fi/LAN printer instead.',
  );
}
