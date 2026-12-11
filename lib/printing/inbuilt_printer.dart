import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'esc_pos.dart';
import 'printer_job_queue.dart';

/// Hardware metadata and SDK initialization status for a device's built-in
/// thermal receipt printer (SUNMI, iMin, or PAX).
class InbuiltPrinterInfo {
  final bool detected;
  final bool initialized;
  final String? vendor;
  final String manufacturer;
  final String model;
  final String? sdkName;
  final String paperSize;
  final String statusText;

  const InbuiltPrinterInfo({
    required this.detected,
    required this.initialized,
    this.vendor,
    this.manufacturer = '',
    this.model = '',
    this.sdkName,
    this.paperSize = PaperSize.mm58,
    this.statusText = 'No supported built-in printer detected.',
  });

  static const InbuiltPrinterInfo notDetected = InbuiltPrinterInfo(
    detected: false,
    initialized: false,
  );

  bool get isReady => detected && initialized;

  String get displayName {
    if (!detected) return 'No Inbuilt Printer';
    final cleanVendor = (vendor ?? '').trim();
    final cleanModel = model.trim();
    if (cleanVendor.isNotEmpty && cleanModel.isNotEmpty) {
      return cleanModel.toLowerCase().contains(cleanVendor.toLowerCase())
          ? 'Built-in $cleanModel'
          : 'Built-in $cleanVendor $cleanModel';
    }
    if (cleanVendor.isNotEmpty) return 'Built-in $cleanVendor Printer';
    return 'Built-in Printer';
  }

  factory InbuiltPrinterInfo.fromMap(Map<dynamic, dynamic> map) {
    final rawPaper = map['paperSize']?.toString().trim();
    final paperSize =
        rawPaper == PaperSize.mm80 ? PaperSize.mm80 : PaperSize.mm58;
    return InbuiltPrinterInfo(
      detected: map['detected'] == true,
      initialized: map['initialized'] == true,
      vendor: map['vendor']?.toString(),
      manufacturer: map['manufacturer']?.toString() ?? '',
      model: map['model']?.toString() ?? '',
      sdkName: map['sdkName']?.toString(),
      paperSize: paperSize,
      statusText: map['statusText']?.toString() ?? '',
    );
  }
}

/// Manages automatic detection, vendor SDK initialization, preference state,
/// and ESC/POS dispatch for built-in thermal printers on SUNMI, iMin, and PAX
/// Android terminals.
///
/// Strictly additive to existing LAN and USB printers: if no built-in printer
/// is present (or the operator disables Order Receipt for it), every print
/// flow falls back seamlessly to the existing LAN/USB setup with zero impact.
class InbuiltPrinterManager {
  InbuiltPrinterManager._();
  static final InbuiltPrinterManager instance = InbuiltPrinterManager._();

  static const String prefsOrderReceiptKey = 'inbuilt_order_receipt_enabled';
  static const MethodChannel _channel = MethodChannel('pos/inbuilt_printer');

  final ValueNotifier<InbuiltPrinterInfo> infoNotifier =
      ValueNotifier<InbuiltPrinterInfo>(InbuiltPrinterInfo.notDetected);

  InbuiltPrinterInfo get currentInfo => infoNotifier.value;

  Future<InbuiltPrinterInfo>? _pendingDetect;

  @visibleForTesting
  Future<InbuiltPrinterInfo> Function()? detectOverride;

  @visibleForTesting
  Future<void> Function(Uint8List bytes, String paperSize)? printRawOverride;

  @visibleForTesting
  void resetForTesting() {
    infoNotifier.value = InbuiltPrinterInfo.notDetected;
    _pendingDetect = null;
    detectOverride = null;
    printRawOverride = null;
  }

  /// Whether built-in Order Receipt printing is enabled on this terminal.
  /// Defaults to `true` so detected SUNMI/iMin/PAX printers work immediately
  /// without manual setup.
  Future<bool> isOrderReceiptEnabled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(prefsOrderReceiptKey) ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> setOrderReceiptEnabled(bool enabled) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefsOrderReceiptKey, enabled);
    } catch (_) {}
  }

  /// Detects device manufacturer/model and initializes the matching vendor
  /// printer SDK when running on Android. Safe no-op on non-Android platforms.
  Future<InbuiltPrinterInfo> autoDetectAndInitialize({
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && infoNotifier.value.isReady) {
      return infoNotifier.value;
    }
    if (_pendingDetect != null) {
      return _pendingDetect!;
    }

    final future = _runDetect(forceRefresh: forceRefresh);
    _pendingDetect = future;
    try {
      return await future;
    } finally {
      if (identical(_pendingDetect, future)) {
        _pendingDetect = null;
      }
    }
  }

  Future<InbuiltPrinterInfo> _runDetect({required bool forceRefresh}) async {
    InbuiltPrinterInfo resolved;
    if (detectOverride != null) {
      try {
        resolved = await detectOverride!();
      } catch (_) {
        resolved = InbuiltPrinterInfo.notDetected;
      }
      infoNotifier.value = resolved;
      return resolved;
    }

    if (kIsWeb || !Platform.isAndroid) {
      resolved = InbuiltPrinterInfo.notDetected;
      infoNotifier.value = resolved;
      return resolved;
    }

    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        forceRefresh ? 'detectAndInit' : 'getStatus',
      );
      resolved = raw != null
          ? InbuiltPrinterInfo.fromMap(raw)
          : InbuiltPrinterInfo.notDetected;
    } on PlatformException {
      resolved = InbuiltPrinterInfo.notDetected;
    } on MissingPluginException {
      resolved = InbuiltPrinterInfo.notDetected;
    } catch (_) {
      resolved = InbuiltPrinterInfo.notDetected;
    }

    infoNotifier.value = resolved;
    return resolved;
  }

  /// True when a supported built-in printer is ready AND enabled for Order
  /// Receipt printing.
  Future<bool> shouldPrintOrderReceipt() async {
    final enabled = await isOrderReceiptEnabled();
    if (!enabled) return false;
    final info = await autoDetectAndInitialize();
    return info.isReady;
  }

  /// Sends pre-built ESC/POS bytes (generated by `buildReceiptBuffer`) directly
  /// to the initialized SUNMI, iMin, or PAX built-in thermal printer.
  ///
  /// Serialized via [PrinterJobQueue] so concurrent auto-prints and manual
  /// cashier prints never interleave on the built-in AIDL/SDK channel.
  Future<void> printRawEscPos(
    Uint8List bytes, {
    String? paperSize,
  }) {
    return PrinterJobQueue.instance.enqueue(
      PrinterJobQueue.inbuiltTransportKey,
      () => _printRawEscPosDirect(bytes, paperSize: paperSize),
    );
  }

  Future<void> _printRawEscPosDirect(
    Uint8List bytes, {
    String? paperSize,
  }) async {
    final info = await autoDetectAndInitialize();
    final effectivePaper = paperSize ?? info.paperSize;

    if (printRawOverride != null) {
      await printRawOverride!(bytes, effectivePaper);
      return;
    }

    if (!info.isReady) {
      throw Exception(
        info.statusText.isNotEmpty
            ? info.statusText
            : 'Built-in thermal printer is not detected.',
      );
    }

    if (kIsWeb || !Platform.isAndroid) {
      throw Exception(
        'Built-in thermal printer is only available on Android POS devices.',
      );
    }

    try {
      await _channel.invokeMethod<bool>('printRawEscPos', {
        'bytes': bytes,
        'paperSize': effectivePaper,
      });
    } on PlatformException catch (err) {
      throw Exception(err.message ?? 'Built-in printer printing failed.');
    } on MissingPluginException {
      throw Exception('Built-in printer channel is unavailable.');
    }
  }
}
