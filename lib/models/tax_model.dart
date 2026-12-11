import 'dart:convert';

import '../constants/app_constants.dart';

double _roundPct(double value) {
  return double.parse(value.toStringAsFixed(4));
}

String formatTaxPercentLabel(double pct) {
  final rounded = _roundPct(pct);
  if (rounded == rounded.roundToDouble()) {
    return rounded.toStringAsFixed(0);
  }
  final s = rounded.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '');
  return s;
}

/// Individual Tax configured for a business (synced from `/api/taxes` & `/api/settings/sync`).
class TaxItemModel {
  final int? id;
  final String name;
  final double percentage;
  final String status;
  final bool isDefault;

  const TaxItemModel({
    this.id,
    required this.name,
    required this.percentage,
    this.status = 'Active',
    this.isDefault = false,
  });

  factory TaxItemModel.fromJson(Map<String, dynamic> json) {
    final rawId = json['tax_id'] ?? json['id'];
    final parsedId = rawId != null ? int.tryParse(rawId.toString()) : null;
    return TaxItemModel(
      id: (parsedId != null && parsedId > 0) ? parsedId : null,
      name: (json['name']?.toString().trim().isNotEmpty == true)
          ? json['name'].toString().trim()
          : 'Tax',
      percentage: AppConstants.parseDouble(json['percentage']),
      status: json['status']?.toString() ?? 'Active',
      isDefault: json['is_default'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        if (id != null) 'tax_id': id,
        'name': name,
        'percentage': percentage,
        'status': status,
        if (isDefault) 'is_default': true,
      };
}

/// Reusable Tax Group combining one or more [TaxItemModel] components.
class TaxGroupModel {
  final int id;
  final String name;
  final String? description;
  final String status;
  final double totalPercentage;
  final List<TaxItemModel> taxes;

  const TaxGroupModel({
    required this.id,
    required this.name,
    this.description,
    this.status = 'Active',
    required this.totalPercentage,
    this.taxes = const [],
  });

  factory TaxGroupModel.fromJson(Map<String, dynamic> json) {
    final rawTaxes = json['taxes'] as List<dynamic>? ?? const [];
    final parsedTaxes = rawTaxes
        .whereType<Map>()
        .map((e) => TaxItemModel.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final sumPct = json['total_percentage'] != null
        ? AppConstants.parseDouble(json['total_percentage'])
        : parsedTaxes.fold<double>(0.0, (s, t) => s + t.percentage);

    return TaxGroupModel(
      id: AppConstants.parseInt(json['id']),
      name: (json['name']?.toString().trim().isNotEmpty == true)
          ? json['name'].toString().trim()
          : 'Tax Group',
      description: json['description']?.toString(),
      status: json['status']?.toString() ?? 'Active',
      totalPercentage: _roundPct(sumPct),
      taxes: parsedTaxes,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        if (description != null) 'description': description,
        'status': status,
        'total_percentage': totalPercentage,
        'tax_ids': taxes.map((t) => t.id).whereType<int>().toList(),
        'taxes': taxes.map((t) => t.toJson()).toList(),
      };
}

/// Order-level or refund-level tax line breakdown entry.
class OrderTaxBreakdownItem {
  final int? taxId;
  final String name;
  final double percentage;
  final double taxableAmount;
  final double taxAmount;
  final bool isDefault;

  const OrderTaxBreakdownItem({
    this.taxId,
    required this.name,
    required this.percentage,
    this.taxableAmount = 0.0,
    required this.taxAmount,
    this.isDefault = false,
  });

  String get componentKey {
    if (taxId != null && taxId! > 0) return 'id:$taxId';
    final clean = name.trim().toLowerCase();
    return 'name:${clean.isEmpty ? 'tax' : clean}:${_roundPct(percentage)}';
  }

  String get displayLabel {
    if (percentage > 0) {
      return '$name (${formatTaxPercentLabel(percentage)}%)';
    }
    return name;
  }

  OrderTaxBreakdownItem copyWith({
    int? taxId,
    String? name,
    double? percentage,
    double? taxableAmount,
    double? taxAmount,
    bool? isDefault,
  }) {
    return OrderTaxBreakdownItem(
      taxId: taxId ?? this.taxId,
      name: name ?? this.name,
      percentage: percentage ?? this.percentage,
      taxableAmount: taxableAmount ?? this.taxableAmount,
      taxAmount: taxAmount ?? this.taxAmount,
      isDefault: isDefault ?? this.isDefault,
    );
  }

  factory OrderTaxBreakdownItem.fromJson(Map<String, dynamic> json) {
    final rawTid = json['tax_id'] ?? json['id'];
    final parsedTid = rawTid != null ? int.tryParse(rawTid.toString()) : null;
    final rawName = (json['name'] ?? json['tax_name'])?.toString().trim() ?? '';
    final rawPct = json['percentage'] ?? json['tax_percentage'];
    final rawAmt = json['tax_amount'] ?? json['refunded_tax_amount'] ?? json['amount'] ?? 0;
    return OrderTaxBreakdownItem(
      taxId: (parsedTid != null && parsedTid > 0) ? parsedTid : null,
      name: rawName.isNotEmpty ? rawName : 'Tax',
      percentage: _roundPct(AppConstants.parseDouble(rawPct)),
      taxableAmount: AppConstants.parseDouble(json['taxable_amount']),
      taxAmount: AppConstants.parseDouble(rawAmt),
      isDefault: json['is_default'] == true,
    );
  }

  /// Parses a JSON array (or encoded JSON string) into merged [OrderTaxBreakdownItem] entries.
  static List<OrderTaxBreakdownItem> parseList(dynamic raw) {
    if (raw == null) return const [];
    dynamic decoded = raw;
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return const [];
      try {
        decoded = jsonDecode(trimmed);
      } catch (_) {
        return const [];
      }
    }
    if (decoded is! List) return const [];
    final merged = <String, OrderTaxBreakdownItem>{};
    for (final entry in decoded) {
      if (entry is! Map) continue;
      final item = OrderTaxBreakdownItem.fromJson(Map<String, dynamic>.from(entry));
      final key = item.componentKey;
      final existing = merged[key];
      if (existing == null) {
        merged[key] = item;
      } else {
        merged[key] = existing.copyWith(
          taxableAmount: double.parse(
            (existing.taxableAmount + item.taxableAmount).toStringAsFixed(2),
          ),
          taxAmount: double.parse(
            (existing.taxAmount + item.taxAmount).toStringAsFixed(2),
          ),
          isDefault: existing.isDefault && item.isDefault,
        );
      }
    }
    return merged.values.toList();
  }

  Map<String, dynamic> toJson() => {
        if (taxId != null) 'tax_id': taxId,
        'name': name,
        'percentage': percentage,
        'taxable_amount': taxableAmount,
        'tax_amount': taxAmount,
        if (isDefault) 'is_default': true,
      };
}

/// Per-line-item tax snapshot stored on `order_items.tax_breakdown`.
class ItemTaxBreakdown {
  final int? taxGroupId;
  final String? taxGroupName;
  final double taxableAmount;
  final double totalTaxAmount;
  final List<OrderTaxBreakdownItem> taxes;

  const ItemTaxBreakdown({
    this.taxGroupId,
    this.taxGroupName,
    this.taxableAmount = 0.0,
    required this.totalTaxAmount,
    this.taxes = const [],
  });

  factory ItemTaxBreakdown.fromJson(Map<String, dynamic> json) {
    final rawGid = json['tax_group_id'];
    final gid = rawGid != null ? int.tryParse(rawGid.toString()) : null;
    final rawTaxes = json['taxes'] as List<dynamic>? ?? const [];
    final taxes = rawTaxes
        .whereType<Map>()
        .map((e) => OrderTaxBreakdownItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final total = json['total_tax_amount'] != null
        ? AppConstants.parseDouble(json['total_tax_amount'])
        : taxes.fold<double>(0.0, (s, t) => s + t.taxAmount);
    return ItemTaxBreakdown(
      taxGroupId: (gid != null && gid > 0) ? gid : null,
      taxGroupName: json['tax_group_name']?.toString(),
      taxableAmount: AppConstants.parseDouble(json['taxable_amount']),
      totalTaxAmount: total,
      taxes: taxes,
    );
  }

  Map<String, dynamic> toJson() => {
        if (taxGroupId != null) 'tax_group_id': taxGroupId,
        if (taxGroupName != null) 'tax_group_name': taxGroupName,
        'taxable_amount': taxableAmount,
        'total_tax_amount': totalTaxAmount,
        'taxes': taxes.map((t) => t.toJson()).toList(),
      };
}

/// Whether [list] has named / multiple individual tax components (beyond a single generic default Tax).
bool hasDetailedTaxBreakdown(List<OrderTaxBreakdownItem> list) {
  if (list.isEmpty) return false;
  if (list.length > 1) return true;
  return !list.first.isDefault;
}
