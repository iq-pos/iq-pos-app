import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'printer_job_queue.dart';

/// Direct port of `electron/printing/lanPrinter.js`.
///
/// Opens a raw TCP socket to the printer (typically port 9100), writes the
/// ESC/POS buffer and closes. Jobs to the same `ipAddress:port` are serialized
/// sequentially via [PrinterJobQueue] so concurrent incoming orders never open
/// conflicting TCP sockets to the same printer.
Future<void> sendToLanPrinter(
  String? ipAddress,
  int? port,
  Uint8List buffer,
) {
  return PrinterJobQueue.instance.enqueue(
    PrinterJobQueue.lanTransportKey(ipAddress, port),
    () => _sendToLanPrinterDirect(ipAddress, port, buffer),
  );
}

Future<void> _sendToLanPrinterDirect(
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
    throw Exception('Connection to the printer timed out.');
  }

  try {
    socket.add(buffer);
    await socket.flush().timeout(
          const Duration(seconds: 5),
          onTimeout: () =>
              throw Exception('Connection to the printer timed out.'),
        );
    await socket.close();
  } catch (_) {
    socket.destroy();
    rethrow;
  }
}
