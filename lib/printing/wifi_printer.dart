import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'printer_job_queue.dart';

/// Raw TCP transport for Wi-Fi thermal printers.
///
/// Mirrors `lan_printer.dart` identically — opens a raw TCP socket to the
/// Wi-Fi printer (typically port 9100), writes the ESC/POS buffer, and closes.
/// Jobs targeting the same `ipAddress:port` are serialized sequentially via
/// [PrinterJobQueue] so concurrent orders never collide.
Future<void> sendToWifiPrinter(
  String? ipAddress,
  int? port,
  Uint8List buffer,
) {
  return PrinterJobQueue.instance.enqueue(
    PrinterJobQueue.wifiTransportKey(ipAddress, port),
    () => _sendToWifiPrinterDirect(ipAddress, port, buffer),
  );
}

Future<void> _sendToWifiPrinterDirect(
  String? ipAddress,
  int? port,
  Uint8List buffer,
) async {
  Socket? socket;
  try {
    socket = await Socket.connect(
      ipAddress ?? '',
      port ?? 9100,
      timeout: const Duration(seconds: 5),
    );
  } on TimeoutException {
    throw Exception('Connection to the Wi-Fi printer timed out.');
  }

  try {
    socket.add(buffer);
    await socket.flush().timeout(
          const Duration(seconds: 5),
          onTimeout: () =>
              throw Exception('Connection to the Wi-Fi printer timed out.'),
        );
    await socket.close();
  } catch (_) {
    socket.destroy();
    rethrow;
  }
}
