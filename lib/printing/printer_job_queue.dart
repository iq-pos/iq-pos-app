import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models/printer_settings_model.dart';

/// Serializes print jobs per destination printer key (LAN IP:port, USB device,
/// built-in thermal printer, etc.) in strict FIFO order.
///
/// Jobs targeting *different* physical printers proceed independently in
/// parallel, while multiple concurrent jobs targeting the *same* printer run
/// sequentially one after another so background auto-prints and manual cashier
/// prints never interleave, open conflicting TCP sockets, or collide on temp files.
class PrinterJobQueue {
  PrinterJobQueue._();
  static final PrinterJobQueue instance = PrinterJobQueue._();

  final Map<String, Future<void>> _tails = <String, Future<void>>{};
  final Random _random = Random.secure();
  int _tempTokenSeq = 0;

  static String lanTransportKey(String? ipAddress, int? port) {
    final host = (ipAddress ?? '').trim().toLowerCase();
    return 'transport:lan:$host:${port ?? 9100}';
  }

  static String wifiTransportKey(String? ipAddress, int? port) {
    final host = (ipAddress ?? '').trim().toLowerCase();
    return 'transport:wifi:$host:${port ?? 9100}';
  }

  static String bluetoothTransportKey(String address) {
    return 'transport:bluetooth:${address.trim().toLowerCase()}';
  }

  static String usbTransportKey(String deviceName) {
    return 'transport:usb:${deviceName.trim().toLowerCase()}';
  }

  static const String inbuiltTransportKey = 'transport:inbuilt';

  static String printerLogicalKey(PrinterSettings printer) {
    final conn = printer.connectionType.trim().toLowerCase();
    if (conn == 'lan') {
      final host = (printer.ipAddress ?? '').trim().toLowerCase();
      return 'printer:lan:$host:${printer.port ?? 9100}';
    }
    if (conn == 'wifi') {
      final host = (printer.ipAddress ?? '').trim().toLowerCase();
      return 'printer:wifi:$host:${printer.port ?? 9100}';
    }
    if (conn == 'bluetooth') {
      final addr = (printer.bluetoothAddress ?? printer.printerName).trim().toLowerCase();
      return 'printer:bluetooth:$addr';
    }
    final dev = (printer.usbDeviceKey ?? printer.printerName).trim().toLowerCase();
    return 'printer:usb:$dev';
  }

  /// Generates a collision-safe UUID v4 token plus monotonic counter even when
  /// multiple print jobs start within the exact same microsecond.
  String nextUniqueTempId() {
    _tempTokenSeq = (_tempTokenSeq + 1) & 0x7fffffff;
    final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // UUID v4 version nibble
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // UUID RFC 4122 variant
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20, 32)}-$_tempTokenSeq';
  }

  /// Enqueues [task] behind any active/pending tasks for [destinationKey].
  ///
  /// Errors from earlier jobs are isolated to their callers and never stall the
  /// queue for subsequent jobs.
  Future<T> enqueue<T>(
    String destinationKey,
    Future<T> Function() task,
  ) {
    final prev = _tails[destinationKey] ?? Future<void>.value();
    final completer = Completer<T>();

    late final Future<void> nextTail;
    nextTail = prev.catchError((_) {}).then((_) async {
      try {
        final result = await task();
        if (!completer.isCompleted) {
          completer.complete(result);
        }
      } catch (err, st) {
        if (!completer.isCompleted) {
          completer.completeError(err, st);
        }
      } finally {
        if (identical(_tails[destinationKey], nextTail)) {
          _tails.remove(destinationKey);
        }
      }
    });

    _tails[destinationKey] = nextTail;
    return completer.future;
  }

  @visibleForTesting
  int get activeQueueCount => _tails.length;

  @visibleForTesting
  Future<void> drainAll() async {
    while (_tails.isNotEmpty) {
      final snapshot = List<Future<void>>.from(_tails.values);
      await Future.wait(snapshot.map((f) => f.catchError((_) {})));
    }
  }
}
