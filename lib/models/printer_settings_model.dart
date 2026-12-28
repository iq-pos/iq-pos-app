import 'dart:convert';

import '../constants/app_constants.dart';
import 'printer_group_model.dart';
import 'receipt_routing_model.dart';

/// Label sticker dimension preset with explicit separate width and height in mm
/// for USB Label Printers.
class UsbLabelSize {
  final String key;
  final String name;
  final int widthMm;
  final int heightMm;

  const UsbLabelSize({
    required this.key,
    required this.name,
    required this.widthMm,
    required this.heightMm,
  });

  static const UsbLabelSize standard = UsbLabelSize(
    key: 'standard',
    name: 'Standard',
    widthMm: 40,
    heightMm: 30,
  );

  static const UsbLabelSize compact = UsbLabelSize(
    key: 'compact',
    name: 'Compact',
    widthMm: 38,
    heightMm: 25,
  );

  static const UsbLabelSize wide = UsbLabelSize(
    key: 'wide',
    name: 'Wide',
    widthMm: 50,
    heightMm: 25,
  );

  static const UsbLabelSize large = UsbLabelSize(
    key: 'large',
    name: 'Large',
    widthMm: 50,
    heightMm: 30,
  );

  static const UsbLabelSize square = UsbLabelSize(
    key: 'square',
    name: 'Square',
    widthMm: 50,
    heightMm: 50,
  );

  static const List<UsbLabelSize> presets = [
    standard,
    compact,
    wide,
    large,
    square,
  ];

  static UsbLabelSize byKey(String? rawKey) {
    final k = (rawKey ?? '').trim().toLowerCase();
    if (k == '50x50' || k == '50*50') return square;
    for (final preset in presets) {
      if (preset.key == k) return preset;
    }
    return standard;
  }

  static UsbLabelSize resolve({
    String? key,
    int? widthMm,
    int? heightMm,
  }) {
    if (key != null && key.trim().isNotEmpty) {
      final preset = byKey(key);
      if (widthMm != null &&
          widthMm > 0 &&
          heightMm != null &&
          heightMm > 0) {
        return UsbLabelSize(
          key: preset.key,
          name: preset.name,
          widthMm: widthMm,
          heightMm: heightMm,
        );
      }
      return preset;
    }
    if (widthMm != null && widthMm > 0 && heightMm != null && heightMm > 0) {
      for (final preset in presets) {
        if (preset.widthMm == widthMm && preset.heightMm == heightMm) {
          return preset;
        }
      }
      return UsbLabelSize(
        key: standard.key,
        name: '$widthMm×${heightMm}mm',
        widthMm: widthMm,
        heightMm: heightMm,
      );
    }
    return standard;
  }

  String get dimensionsLabel => '$widthMm × $heightMm mm';
}

/// Dart mirror of the Electron `printer_settings` table row.
///
/// Field names are kept snake_case in JSON so the persisted shape matches the
/// SQLite columns the JavaScript implementation uses.
class PrinterSettings {
  final int id;
  final String businessName;
  final String printerName;
  final String connectionType; // 'usb' | 'lan' | 'wifi' | 'bluetooth'

  /// Bluetooth MAC address (`AA:BB:CC:DD:EE:FF`) when [connectionType] is `'bluetooth'`.
  final String? bluetoothAddress;

  /// How the platform addresses this USB printer, when that differs from the
  /// name shown to the operator.
  ///
  /// On Windows the two are the same string — the spooler's printer name. On
  /// Android there is no spooler and the device is addressed by
  /// `usb:<vendor>:<product>`, which nobody wants to read off a list, so the
  /// readable manufacturer/product goes in [printerName] and the key lives
  /// here. Null on every printer saved before this split, where [printerName]
  /// is still the address.
  final String? usbDeviceKey;

  final String? ipAddress;
  final int? port;
  final String paperSize; // 'mm58' | 'mm80'
  final String? storeLogoPath; // filename inside the store-logos dir
  final String? addrLine1;
  final String? addrLine2;
  final String? addrLine3;
  final String? addrLine4;
  final String? phoneNumber;
  final bool isDefault;
  final bool isEnabled;

  /// Whether customer receipts print on this machine.
  ///
  /// Every printer carries its own copy of this and [kitchenReceiptEnabled],
  /// so a site with ten printers has ten independent pairs and changing one
  /// cannot reach any of the others. All four combinations are reachable,
  /// including both off — that printer stays configured and simply receives
  /// nothing.
  final bool orderReceiptEnabled;

  /// Whether kitchen tickets print on this machine.
  final bool kitchenReceiptEnabled;

  /// Whether reports (Cash Register, Reports Screen, Analytics Dashboard)
  /// print on this machine.
  final bool printReports;

  /// USB-only **Label Printer** ON/OFF toggle (`true` = ON, `false` = OFF).
  ///
  /// - **ON (`true`):** USB printer acts as a regular receipt printer (Order
  ///   Receipts, Kitchen Receipts, Reports).
  /// - **OFF (`false`):** USB printer acts exclusively as a 30 × 50 mm Label
  ///   Printer (prints individual product labels only — never Order Receipts,
  ///   Kitchen Receipts, Void Tickets, or Reports).
  ///
  /// Strictly scoped to `connectionType == 'usb'`; LAN printers ignore this
  /// completely and are never affected.
  final bool labelPrinterToggle;

  /// Command language emitted when [isUsbLabelPrinterMode] is true:
  /// `'tspl'` (default for gap sticker printers) or `'escpos'`.
  final String labelProtocol;

  /// Selected barcode/label sticker size preset key (`'standard'` | `'compact'` | `'wide'` | `'large'`)
  /// for USB printers in Label Printer mode.
  final String labelSize;

  /// Separate label width in millimeters (e.g. `40`, `38`, `50`).
  final int labelWidthMm;

  /// Separate label height in millimeters (e.g. `30`, `25`).
  final int labelHeightMm;

  /// Linked Printer Group(s) for category-based or product-based kitchen routing.
  ///
  /// [printerGroups] holds all assigned groups (supporting multi-group
  /// selection per printer), while the single-group fields remain populated
  /// from the primary group for backwards compatibility.
  final List<PrinterGroupModel> printerGroups;
  final int? printerGroupId;
  final String? printerGroupName;
  final String? assignmentType; // 'Category' | 'Product' | null
  final List<int> categoryIds;
  final List<int> productIds;
  final List<String> categoryNames;
  final List<String> productNames;

  const PrinterSettings({
    required this.id,
    this.businessName = '',
    required this.printerName,
    this.connectionType = 'usb',
    this.bluetoothAddress,
    this.usbDeviceKey,
    this.ipAddress,
    this.port,
    this.paperSize = 'mm80',
    this.storeLogoPath,
    this.addrLine1,
    this.addrLine2,
    this.addrLine3,
    this.addrLine4,
    this.phoneNumber,
    this.isDefault = false,
    this.isEnabled = true,
    this.orderReceiptEnabled = true,
    this.kitchenReceiptEnabled = true,
    this.printReports = false,
    this.labelPrinterToggle = true,
    this.labelProtocol = 'tspl',
    this.labelSize = 'standard',
    this.labelWidthMm = 40,
    this.labelHeightMm = 30,
    this.printerGroups = const [],
    this.printerGroupId,
    this.printerGroupName,
    this.assignmentType,
    this.categoryIds = const [],
    this.productIds = const [],
    this.categoryNames = const [],
    this.productNames = const [],
  });

  /// Effective list of assigned Printer Groups, preserving single-group configs.
  List<PrinterGroupModel> get effectivePrinterGroups {
    if (printerGroups.isNotEmpty) {
      final seen = <int>{};
      final unique = <PrinterGroupModel>[];
      for (final g in printerGroups) {
        if (g.id > 0 && seen.add(g.id)) {
          unique.add(g);
        }
      }
      if (unique.isNotEmpty) return unique;
    }
    if (printerGroupId != null && printerGroupId! > 0) {
      return [
        PrinterGroupModel(
          id: printerGroupId!,
          name: printerGroupName ?? '',
          assignmentType: assignmentType ?? 'Category',
          categoryIds: categoryIds,
          productIds: productIds,
          categoryNames: categoryNames,
          productNames: productNames,
        ),
      ];
    }
    return const [];
  }

  List<int> get effectivePrinterGroupIds =>
      effectivePrinterGroups.map((g) => g.id).toList();

  bool get hasItemFilter => effectivePrinterGroups.any((g) => g.hasItemFilter);

  /// Whether this printer is configured to take [role].
  ///
  /// Says nothing about [isEnabled]. The two questions are deliberately
  /// separate — "is this machine switched on" and "what does it print" — and
  /// [printsNow] is the one that answers both at once.
  bool prints(ReceiptRole role) => switch (role) {
        ReceiptRole.orderReceipt => orderReceiptEnabled,
        ReceiptRole.kitchenReceipt => kitchenReceiptEnabled,
      };

  bool get isUsb => connectionType.trim().toLowerCase() == 'usb';

  bool get isLan => connectionType.trim().toLowerCase() == 'lan';

  bool get isWifi => connectionType.trim().toLowerCase() == 'wifi';

  bool get isBluetooth => connectionType.trim().toLowerCase() == 'bluetooth';

  bool get isNetwork => isLan || isWifi;

  /// True ONLY when this is a USB printer and its **Label Printer** toggle is OFF.
  ///
  /// When true, this printer produces 30 × 50 mm individual product labels only
  /// and is excluded from Order Receipts, Kitchen Receipts, Void Tickets, and Reports.
  /// LAN printers always return `false`.
  bool get isUsbLabelPrinterMode => isUsb && !labelPrinterToggle;

  /// True when this is a USB printer with its Label Printer toggle ON
  /// (operating as a regular receipt printer).
  bool get isUsbReceiptPrinterMode => isUsb && labelPrinterToggle;

  /// Effective label dimension preset (`widthMm × heightMm`) for USB Label Printers.
  UsbLabelSize get resolvedLabelSize => UsbLabelSize.resolve(
        key: labelSize,
        widthMm: labelWidthMm,
        heightMm: labelHeightMm,
      );

  /// Whether paper will actually come out of this machine for [role].
  ///
  /// A printer switched off as a device (or a USB printer switched to Label
  /// Printer mode) prints no Order or Kitchen receipts regardless of its receipt
  /// toggles.
  bool printsNow(ReceiptRole role) =>
      isEnabled && !isUsbLabelPrinterMode && prints(role);

  /// Whether paper will actually come out of this machine for reports.
  bool get printsReportsNow =>
      isEnabled && !isUsbLabelPrinterMode && printReports;

  /// Flips one receipt type, leaving the other exactly as it was.
  PrinterSettings withRole(ReceiptRole role, bool enabled) => switch (role) {
        ReceiptRole.orderReceipt => copyWith(orderReceiptEnabled: enabled),
        ReceiptRole.kitchenReceipt => copyWith(kitchenReceiptEnabled: enabled),
      };

  factory PrinterSettings.fromJson(Map<String, dynamic> j) {
    final legacyGroupIdRaw = j['printer_group_id'] ?? j['printerGroupId'];
    final legacyGroupId =
        legacyGroupIdRaw != null ? AppConstants.parseInt(legacyGroupIdRaw) : null;
    final cleanLegacyId =
        (legacyGroupId != null && legacyGroupId > 0) ? legacyGroupId : null;
    final legacyName = j['printer_group_name'] as String? ??
        j['printerGroupName'] as String?;
    final legacyType = j['assignment_type'] as String? ??
        j['assignmentType'] as String?;
    final legacyCatIds = _parseIntList(j['category_ids'] ?? j['categoryIds']);
    final legacyProdIds = _parseIntList(j['product_ids'] ?? j['productIds']);
    final legacyCatNames =
        _parseStringList(j['category_names'] ?? j['categoryNames']);
    final legacyProdNames =
        _parseStringList(j['product_names'] ?? j['productNames']);

    final rawGroups = j['printer_groups'] ?? j['printerGroups'];
    final rawGroupIds =
        _parseIntList(j['printer_group_ids'] ?? j['printerGroupIds']);

    final groupMap = <int, PrinterGroupModel>{};
    final orderedIds = <int>[];

    if (rawGroups is List) {
      for (final entry in rawGroups) {
        if (entry is Map) {
          final parsed =
              PrinterGroupModel.fromJson(Map<String, dynamic>.from(entry));
          if (parsed.id > 0 && !groupMap.containsKey(parsed.id)) {
            groupMap[parsed.id] = parsed;
            orderedIds.add(parsed.id);
          }
        }
      }
    }

    for (final gid in rawGroupIds) {
      if (gid > 0 && !groupMap.containsKey(gid)) {
        groupMap[gid] = PrinterGroupModel(
          id: gid,
          name: (gid == cleanLegacyId && legacyName != null) ? legacyName : '',
          assignmentType: (gid == cleanLegacyId && legacyType != null)
              ? legacyType
              : 'Category',
          categoryIds: gid == cleanLegacyId ? legacyCatIds : const [],
          productIds: gid == cleanLegacyId ? legacyProdIds : const [],
          categoryNames: gid == cleanLegacyId ? legacyCatNames : const [],
          productNames: gid == cleanLegacyId ? legacyProdNames : const [],
        );
        orderedIds.add(gid);
      }
    }

    // Backwards-compatible fallback when only single-group JSON keys exist.
    final hasExplicitMultiKey = j.containsKey('printer_group_ids') ||
        j.containsKey('printerGroupIds') ||
        j.containsKey('printer_groups') ||
        j.containsKey('printerGroups');
    if (orderedIds.isEmpty && !hasExplicitMultiKey && cleanLegacyId != null) {
      groupMap[cleanLegacyId] = PrinterGroupModel(
        id: cleanLegacyId,
        name: legacyName ?? '',
        assignmentType: legacyType ?? 'Category',
        categoryIds: legacyCatIds,
        productIds: legacyProdIds,
        categoryNames: legacyCatNames,
        productNames: legacyProdNames,
      );
      orderedIds.add(cleanLegacyId);
    }

    final resolvedGroups = orderedIds.map((id) => groupMap[id]!).toList();
    final primary = resolvedGroups.isNotEmpty ? resolvedGroups.first : null;

    final rawConnectionType = j['connection_type'] as String? ?? 'usb';
    final isUsbConn = rawConnectionType.trim().toLowerCase() == 'usb';
    final parsedLabelWidth = j['label_width_mm'] != null
        ? AppConstants.parseInt(j['label_width_mm'])
        : null;
    final parsedLabelHeight = j['label_height_mm'] != null
        ? AppConstants.parseInt(j['label_height_mm'])
        : null;
    final resolvedUsbLabelSize = isUsbConn
        ? UsbLabelSize.resolve(
            key: j['label_size'] as String?,
            widthMm: parsedLabelWidth,
            heightMm: parsedLabelHeight,
          )
        : UsbLabelSize.standard;

    return PrinterSettings(
      id: AppConstants.parseInt(j['id']),
      businessName: j['business_name'] as String? ?? '',
      printerName: j['printer_name'] as String? ?? '',
      connectionType: rawConnectionType,
      bluetoothAddress: j['bluetooth_address'] as String?,
      usbDeviceKey: j['usb_device_key'] as String?,
      ipAddress: j['ip_address'] as String?,
      port: j['port'] != null ? AppConstants.parseInt(j['port']) : null,
      paperSize: j['paper_size'] as String? ?? 'mm80',
      storeLogoPath: j['store_logo_path'] as String?,
      addrLine1: j['addr_line1'] as String?,
      addrLine2: j['addr_line2'] as String?,
      addrLine3: j['addr_line3'] as String?,
      addrLine4: j['addr_line4'] as String?,
      phoneNumber: j['phone_number'] as String?,
      isDefault: _truthy(j['is_default']),
      isEnabled: j['is_enabled'] == null ? true : _truthy(j['is_enabled']),
      // Both default to on for a printer saved before per-printer receipt
      // toggles existed. What those installs were *actually* printing is not
      // decided here though — the routing table they used is read once by
      // PrinterService, which stamps these flags to match. This is only the
      // floor for a printer that has no history at all.
      orderReceiptEnabled: j['order_receipt_enabled'] == null
          ? true
          : _truthy(j['order_receipt_enabled']),
      kitchenReceiptEnabled: _legacyKitchenFlag(j),
      printReports: _truthy(j['print_reports']),
      labelPrinterToggle: !isUsbConn || j['label_printer_toggle'] == null
          ? true
          : _truthy(j['label_printer_toggle']),
      labelProtocol: isUsbConn
          ? _normalizeLabelProtocol(j['label_protocol'])
          : 'tspl',
      labelSize: resolvedUsbLabelSize.key,
      labelWidthMm: resolvedUsbLabelSize.widthMm,
      labelHeightMm: resolvedUsbLabelSize.heightMm,
      printerGroups: resolvedGroups,
      printerGroupId: primary?.id,
      printerGroupName: primary != null
          ? (primary.name.isNotEmpty ? primary.name : legacyName)
          : null,
      assignmentType: primary?.assignmentType,
      categoryIds: primary != null ? primary.categoryIds : const [],
      productIds: primary != null ? primary.productIds : const [],
      categoryNames: primary != null ? primary.categoryNames : const [],
      productNames: primary != null ? primary.productNames : const [],
    );
  }

  static List<int> _parseIntList(dynamic raw) {
    if (raw == null) return const [];
    if (raw is List) {
      return raw
          .map((e) => AppConstants.parseInt(e))
          .where((e) => e > 0)
          .toList();
    }
    if (raw is String && raw.trim().isNotEmpty) {
      final trimmed = raw.trim();
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is List) {
          return decoded
              .map((e) => AppConstants.parseInt(e))
              .where((e) => e > 0)
              .toList();
        }
      } catch (_) {
        return trimmed
            .split(',')
            .map((e) => AppConstants.parseInt(e.trim()))
            .where((e) => e > 0)
            .toList();
      }
    }
    return const [];
  }

  static List<String> _parseStringList(dynamic raw) {
    if (raw == null) return const [];
    if (raw is List) {
      return raw
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }
    return const [];
  }

  /// The kitchen toggle, falling back through the flag it replaced.
  ///
  /// `print_kitchen_ticket` was the per-printer setting before routing, and a
  /// site that turned it off for a counter printer meant it. Reading it here
  /// keeps that intent through the upgrade instead of quietly sending tickets
  /// to a machine somebody had deliberately excluded.
  static bool _legacyKitchenFlag(Map<String, dynamic> j) {
    if (j['kitchen_receipt_enabled'] != null) {
      return _truthy(j['kitchen_receipt_enabled']);
    }
    if (j['print_kitchen_ticket'] != null) {
      return _truthy(j['print_kitchen_ticket']);
    }
    return true;
  }

  Map<String, dynamic> toJson() {
    final groups = effectivePrinterGroups;
    final primary = groups.isNotEmpty ? groups.first : null;
    return {
      'id': id,
      'business_name': businessName,
      'printer_name': printerName,
      'connection_type': connectionType,
      if (bluetoothAddress != null) 'bluetooth_address': bluetoothAddress,
      'usb_device_key': usbDeviceKey,
      'ip_address': ipAddress,
      'port': port,
      'paper_size': paperSize,
      'store_logo_path': storeLogoPath,
      'addr_line1': addrLine1,
      'addr_line2': addrLine2,
      'addr_line3': addrLine3,
      'addr_line4': addrLine4,
      'phone_number': phoneNumber,
      'is_default': isDefault ? 1 : 0,
      'is_enabled': isEnabled ? 1 : 0,
      'order_receipt_enabled': orderReceiptEnabled ? 1 : 0,
      'kitchen_receipt_enabled': kitchenReceiptEnabled ? 1 : 0,
      'print_reports': printReports ? 1 : 0,
      if (isUsb) ...{
        'label_printer_toggle': labelPrinterToggle ? 1 : 0,
        'label_protocol': _normalizeLabelProtocol(labelProtocol),
        'label_size': resolvedLabelSize.key,
        'label_width_mm': resolvedLabelSize.widthMm,
        'label_height_mm': resolvedLabelSize.heightMm,
      },
      'printer_group_id': primary?.id ?? printerGroupId,
      'printer_group_name': (primary?.name.isNotEmpty == true)
          ? primary!.name
          : printerGroupName,
      'assignment_type': primary?.assignmentType ?? assignmentType,
      'category_ids': primary != null ? primary.categoryIds : categoryIds,
      'product_ids': primary != null ? primary.productIds : productIds,
      'category_names': primary != null ? primary.categoryNames : categoryNames,
      'product_names': primary != null ? primary.productNames : productNames,
      'printer_group_ids': groups.map((g) => g.id).toList(),
      'printer_groups': groups.map((g) => g.toJson()).toList(),
    };
  }

  PrinterSettings copyWith({
    int? id,
    String? businessName,
    String? printerName,
    String? connectionType,
    String? bluetoothAddress,
    String? usbDeviceKey,
    String? ipAddress,
    int? port,
    String? paperSize,
    String? storeLogoPath,
    String? addrLine1,
    String? addrLine2,
    String? addrLine3,
    String? addrLine4,
    String? phoneNumber,
    bool? isDefault,
    bool? isEnabled,
    bool? orderReceiptEnabled,
    bool? kitchenReceiptEnabled,
    bool? printReports,
    bool? labelPrinterToggle,
    String? labelProtocol,
    String? labelSize,
    int? labelWidthMm,
    int? labelHeightMm,
    List<PrinterGroupModel>? printerGroups,
    int? printerGroupId,
    String? printerGroupName,
    String? assignmentType,
    List<int>? categoryIds,
    List<int>? productIds,
    List<String>? categoryNames,
    List<String>? productNames,
    bool clearPrinterGroup = false,
  }) {
    final List<PrinterGroupModel> nextGroups;
    final int? nextPrimaryId;
    final String? nextPrimaryName;
    final String? nextType;
    final List<int> nextCatIds;
    final List<int> nextProdIds;
    final List<String> nextCatNames;
    final List<String> nextProdNames;

    if (clearPrinterGroup) {
      nextGroups = const [];
      nextPrimaryId = null;
      nextPrimaryName = null;
      nextType = null;
      nextCatIds = const [];
      nextProdIds = const [];
      nextCatNames = const [];
      nextProdNames = const [];
    } else if (printerGroups != null) {
      nextGroups = List<PrinterGroupModel>.unmodifiable(printerGroups);
      final primary = nextGroups.isNotEmpty ? nextGroups.first : null;
      nextPrimaryId = primary?.id;
      nextPrimaryName = primary?.name;
      nextType = primary?.assignmentType;
      nextCatIds = primary?.categoryIds ?? const [];
      nextProdIds = primary?.productIds ?? const [];
      nextCatNames = primary?.categoryNames ?? const [];
      nextProdNames = primary?.productNames ?? const [];
    } else if (printerGroupId != null ||
        printerGroupName != null ||
        assignmentType != null ||
        categoryIds != null ||
        productIds != null ||
        categoryNames != null ||
        productNames != null) {
      nextPrimaryId = printerGroupId ?? this.printerGroupId;
      nextPrimaryName = printerGroupName ?? this.printerGroupName;
      nextType = assignmentType ?? this.assignmentType;
      nextCatIds = categoryIds ?? this.categoryIds;
      nextProdIds = productIds ?? this.productIds;
      nextCatNames = categoryNames ?? this.categoryNames;
      nextProdNames = productNames ?? this.productNames;
      nextGroups = (nextPrimaryId != null && nextPrimaryId > 0)
          ? [
              PrinterGroupModel(
                id: nextPrimaryId,
                name: nextPrimaryName ?? '',
                assignmentType: nextType ?? 'Category',
                categoryIds: nextCatIds,
                productIds: nextProdIds,
                categoryNames: nextCatNames,
                productNames: nextProdNames,
              ),
              ...this.printerGroups.skip(1),
            ]
          : this.printerGroups;
    } else {
      nextGroups = this.printerGroups;
      nextPrimaryId = this.printerGroupId;
      nextPrimaryName = this.printerGroupName;
      nextType = this.assignmentType;
      nextCatIds = this.categoryIds;
      nextProdIds = this.productIds;
      nextCatNames = this.categoryNames;
      nextProdNames = this.productNames;
    }

    final nextConnectionType = connectionType ?? this.connectionType;
    final isNextUsb = nextConnectionType.trim().toLowerCase() == 'usb';
    final nextLabelSize = isNextUsb
        ? UsbLabelSize.resolve(
            key: labelSize ?? this.labelSize,
            widthMm: labelWidthMm ??
                (labelSize != null ? null : this.labelWidthMm),
            heightMm: labelHeightMm ??
                (labelSize != null ? null : this.labelHeightMm),
          )
        : UsbLabelSize.standard;

    return PrinterSettings(
      id: id ?? this.id,
      businessName: businessName ?? this.businessName,
      printerName: printerName ?? this.printerName,
      connectionType: nextConnectionType,
      bluetoothAddress: bluetoothAddress ?? this.bluetoothAddress,
      usbDeviceKey: usbDeviceKey ?? this.usbDeviceKey,
      ipAddress: ipAddress ?? this.ipAddress,
      port: port ?? this.port,
      paperSize: paperSize ?? this.paperSize,
      storeLogoPath: storeLogoPath ?? this.storeLogoPath,
      addrLine1: addrLine1 ?? this.addrLine1,
      addrLine2: addrLine2 ?? this.addrLine2,
      addrLine3: addrLine3 ?? this.addrLine3,
      addrLine4: addrLine4 ?? this.addrLine4,
      phoneNumber: phoneNumber ?? this.phoneNumber,
      isDefault: isDefault ?? this.isDefault,
      isEnabled: isEnabled ?? this.isEnabled,
      orderReceiptEnabled: orderReceiptEnabled ?? this.orderReceiptEnabled,
      kitchenReceiptEnabled:
          kitchenReceiptEnabled ?? this.kitchenReceiptEnabled,
      printReports: printReports ?? this.printReports,
      labelPrinterToggle:
          isNextUsb ? (labelPrinterToggle ?? this.labelPrinterToggle) : true,
      labelProtocol: isNextUsb
          ? _normalizeLabelProtocol(labelProtocol ?? this.labelProtocol)
          : 'tspl',
      labelSize: nextLabelSize.key,
      labelWidthMm: nextLabelSize.widthMm,
      labelHeightMm: nextLabelSize.heightMm,
      printerGroups: nextGroups,
      printerGroupId: nextPrimaryId,
      printerGroupName: nextPrimaryName,
      assignmentType: nextType,
      categoryIds: nextCatIds,
      productIds: nextProdIds,
      categoryNames: nextCatNames,
      productNames: nextProdNames,
    );
  }

  static String _normalizeLabelProtocol(dynamic raw) {
    final v = (raw ?? '').toString().trim().toLowerCase();
    return v == 'escpos' ? 'escpos' : 'tspl';
  }

  static bool _truthy(dynamic v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    if (v is String) return v == '1' || v.toLowerCase() == 'true';
    return false;
  }
}

/// A printer detected on the operating system (`printers:getSystemPrinters`).
class SystemPrinter {
  final String name;
  final String displayName;

  const SystemPrinter({required this.name, required this.displayName});
}

/// Result of a print job — mirrors the `{ success, printerName, error }`
/// object the Electron IPC handlers return.
class PrintResult {
  final bool success;
  final String? printerName;
  final String? error;

  const PrintResult({required this.success, this.printerName, this.error});
}
