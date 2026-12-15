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
  final String? taxSource; // 'product_wise' | 'tax_group' | 'overall'

  const OrderTaxBreakdownItem({
    this.taxId,
    required this.name,
    required this.percentage,
    this.taxableAmount = 0.0,
    required this.taxAmount,
    this.isDefault = false,
    this.taxSource,
  });

  String get componentKey {
    final prefix = taxSource == 'product_wise' ? 'pw:' : '';
    if (taxId != null && taxId! > 0) return '${prefix}id:$taxId';
    final clean = name.trim().toLowerCase();
    return '${prefix}name:${clean.isEmpty ? 'tax' : clean}:${_roundPct(percentage)}';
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
    String? taxSource,
  }) {
    return OrderTaxBreakdownItem(
      taxId: taxId ?? this.taxId,
      name: name ?? this.name,
      percentage: percentage ?? this.percentage,
      taxableAmount: taxableAmount ?? this.taxableAmount,
      taxAmount: taxAmount ?? this.taxAmount,
      isDefault: isDefault ?? this.isDefault,
      taxSource: taxSource ?? this.taxSource,
    );
  }

  factory OrderTaxBreakdownItem.fromJson(Map<String, dynamic> json) {
    final rawTid = json['tax_id'] ?? json['id'];
    final parsedTid = rawTid != null ? int.tryParse(rawTid.toString()) : null;
    final rawName = (json['name'] ?? json['tax_name'])?.toString().trim() ?? '';
    final rawPct = json['percentage'] ?? json['tax_percentage'];
    final rawAmt = json['tax_amount'] ?? json['refunded_tax_amount'] ?? json['amount'] ?? 0;
    final rawSrc = json['tax_source']?.toString().trim();
    return OrderTaxBreakdownItem(
      taxId: (parsedTid != null && parsedTid > 0) ? parsedTid : null,
      name: rawName.isNotEmpty ? rawName : 'Tax',
      percentage: _roundPct(AppConstants.parseDouble(rawPct)),
      taxableAmount: AppConstants.parseDouble(json['taxable_amount']),
      taxAmount: AppConstants.parseDouble(rawAmt),
      isDefault: json['is_default'] == true,
      taxSource: (rawSrc != null && rawSrc.isNotEmpty) ? rawSrc : null,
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
        if (taxSource != null) 'tax_source': taxSource,
      };
}

/// Per-line-item tax snapshot stored on `order_items.tax_breakdown`.
class ItemTaxBreakdown {
  final String? source; // 'product_wise' | 'tax_group' | 'overall'
  final bool productTaxEnabled;
  final String? productTaxType;
  final int? productTaxId;
  final int? productTaxGroupId;
  final String? productTaxName;
  final double? productTaxPercentage;
  final int? taxGroupId;
  final String? taxGroupName;
  final double taxableAmount;
  final double totalTaxAmount;
  final List<OrderTaxBreakdownItem> taxes;

  const ItemTaxBreakdown({
    this.source,
    this.productTaxEnabled = false,
    this.productTaxType,
    this.productTaxId,
    this.productTaxGroupId,
    this.productTaxName,
    this.productTaxPercentage,
    this.taxGroupId,
    this.taxGroupName,
    this.taxableAmount = 0.0,
    required this.totalTaxAmount,
    this.taxes = const [],
  });

  factory ItemTaxBreakdown.fromJson(Map<String, dynamic> json) {
    final rawGid = json['tax_group_id'];
    final gid = rawGid != null ? int.tryParse(rawGid.toString()) : null;
    final rawTid = json['product_tax_id'];
    final pTid = rawTid != null ? int.tryParse(rawTid.toString()) : null;
    final rawPGid = json['product_tax_group_id'];
    final pGid = rawPGid != null ? int.tryParse(rawPGid.toString()) : null;
    final rawTaxes = json['taxes'] as List<dynamic>? ?? const [];
    final taxes = rawTaxes
        .whereType<Map>()
        .map((e) => OrderTaxBreakdownItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final total = json['total_tax_amount'] != null
        ? AppConstants.parseDouble(json['total_tax_amount'])
        : taxes.fold<double>(0.0, (s, t) => s + t.taxAmount);
    final rawSource = json['source']?.toString().trim();
    final isPw = json['product_tax_enabled'] == true ||
        json['product_tax_enabled'] == 1 ||
        rawSource == 'product_wise';
    return ItemTaxBreakdown(
      source: (rawSource != null && rawSource.isNotEmpty)
          ? rawSource
          : (isPw ? 'product_wise' : null),
      productTaxEnabled: isPw,
      productTaxType: json['product_tax_type']?.toString(),
      productTaxId: (pTid != null && pTid > 0) ? pTid : null,
      productTaxGroupId: (pGid != null && pGid > 0) ? pGid : null,
      productTaxName: json['product_tax_name']?.toString(),
      productTaxPercentage: json['product_tax_percentage'] != null
          ? AppConstants.parseDouble(json['product_tax_percentage'])
          : null,
      taxGroupId: (gid != null && gid > 0) ? gid : null,
      taxGroupName: json['tax_group_name']?.toString(),
      taxableAmount: AppConstants.parseDouble(json['taxable_amount']),
      totalTaxAmount: total,
      taxes: taxes,
    );
  }

  static ItemTaxBreakdown? tryParse(dynamic raw) {
    if (raw == null) return null;
    if (raw is ItemTaxBreakdown) return raw;
    if (raw is Map) {
      return ItemTaxBreakdown.fromJson(Map<String, dynamic>.from(raw));
    }
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return ItemTaxBreakdown.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        if (source != null) 'source': source,
        if (productTaxEnabled) 'product_tax_enabled': true,
        if (productTaxEnabled && productTaxType != null)
          'product_tax_type': productTaxType,
        if (productTaxEnabled && productTaxId != null)
          'product_tax_id': productTaxId,
        if (productTaxEnabled && productTaxGroupId != null)
          'product_tax_group_id': productTaxGroupId,
        if (productTaxEnabled && productTaxName != null)
          'product_tax_name': productTaxName,
        if (productTaxEnabled && productTaxPercentage != null)
          'product_tax_percentage': productTaxPercentage,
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
  return !list.first.isDefault || list.first.taxSource == 'product_wise';
}
