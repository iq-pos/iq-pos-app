// ══════════════════════════════════════════════════════
//  BARCODE SCANNER MODELS
//
//  The two things every screen in the POS deals with: a scanner device that
//  can be listed and selected, and a scan that just happened.
// ══════════════════════════════════════════════════════

/// How a scanner reaches this machine.
///
/// Only the two the POS supports. A Bluetooth scanner is one paired through the
/// computer's USB Bluetooth dongle — from the app's side it is still one HID
/// device, and the distinction exists so the operator can tell two scanners
/// apart in the list.
enum ScannerConnectionType { usb, bluetooth }

extension ScannerConnectionTypeInfo on ScannerConnectionType {
  String get label {
    switch (this) {
      case ScannerConnectionType.usb:
        return 'USB';
      case ScannerConnectionType.bluetooth:
        return 'Bluetooth';
    }
  }

  /// Stored form, so a selection survives a restart even if the enum grows.
  String get storageKey => name;

  static ScannerConnectionType fromStorage(String? value) {
    return value == ScannerConnectionType.bluetooth.name
        ? ScannerConnectionType.bluetooth
        : ScannerConnectionType.usb;
  }
}

/// One scanner the operating system currently knows about.
class ScannerDevice {
  /// Stable OS identifier — the Windows PnP instance id.
  ///
  /// The selection is stored against this rather than the display name, because
  /// two identical scanners on one till share a name and would otherwise both
  /// light up as selected.
  final String id;

  final String name;
  final ScannerConnectionType connectionType;

  /// False when the device is paired/installed but not currently reachable —
  /// a Bluetooth scanner that has gone to sleep, or a USB one that was
  /// unplugged without being removed from Windows.
  final bool isConnected;

  const ScannerDevice({
    required this.id,
    required this.name,
    required this.connectionType,
    required this.isConnected,
  });

  /// A device remembered from the last selection but absent from the current
  /// scan of the bus.
  ///
  /// Kept in the list rather than dropped, so unplugging the selected scanner
  /// shows it as Disconnected instead of silently emptying the screen and
  /// losing which one the till was set up to use.
  ScannerDevice asDisconnected() => ScannerDevice(
        id: id,
        name: name,
        connectionType: connectionType,
        isConnected: false,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'connection_type': connectionType.storageKey,
      };

  factory ScannerDevice.fromJson(Map<String, dynamic> json) => ScannerDevice(
        id: json['id']?.toString() ?? '',
        name: json['name']?.toString() ?? 'Scanner',
        connectionType: ScannerConnectionTypeInfo.fromStorage(
          json['connection_type']?.toString(),
        ),
        // Never trusted from storage: whether a device is reachable is a fact
        // about right now, and the first refresh after start-up settles it.
        isConnected: false,
      );

  @override
  bool operator ==(Object other) =>
      other is ScannerDevice &&
      other.id == id &&
      other.name == name &&
      other.connectionType == connectionType &&
      other.isConnected == isConnected;

  @override
  int get hashCode => Object.hash(id, name, connectionType, isConnected);
}

/// One completed read, broadcast to whichever screen is listening.
///
/// Carries the scanner alongside the number because a till can have two — the
/// counter's USB gun and a Bluetooth one on the floor — and a screen showing
/// "which device did that come from" is how a mis-scanned item gets traced.
class BarcodeScanEvent {
  /// Exactly what the scanner sent, trimmed. Never a SKU: the lookup that
  /// follows is barcode → product → SKU.
  final String barcode;

  /// Name of the active scanner, or a generic label when none is selected.
  final String scannerName;

  final ScannerConnectionType? connectionType;
  final DateTime scannedAt;

  BarcodeScanEvent({
    required this.barcode,
    required this.scannerName,
    this.connectionType,
    DateTime? scannedAt,
  }) : scannedAt = scannedAt ?? DateTime.now();

  @override
  String toString() =>
      'BarcodeScanEvent($barcode from $scannerName'
      '${connectionType != null ? ' • ${connectionType!.label}' : ''})';
}
