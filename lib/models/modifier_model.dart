import 'product_model.dart';

double _roundMoney(double value) => (value * 100).roundToDouble() / 100;

int? _parseInt(dynamic v) {
  if (v == null) return null;
  if (v is int) return v;
  return int.tryParse(v.toString());
}

double _parseDouble(dynamic v, [double fallback = 0.0]) {
  if (v == null) return fallback;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString()) ?? fallback;
}

class ModifierModel {
  final int id;
  final String? businessId;
  final String name;
  final double price;
  final String status;
  final String? updatedAt;

  const ModifierModel({
    required this.id,
    this.businessId,
    required this.name,
    required this.price,
    this.status = 'Active',
    this.updatedAt,
  });

  bool get isActive => status == 'Active';

  factory ModifierModel.fromJson(Map<String, dynamic> json) {
    return ModifierModel(
      id: _parseInt(json['modifier_id'] ?? json['id']) ?? 0,
      businessId: json['business_id']?.toString(),
      name: (json['modifier_name'] ?? json['name'] ?? '').toString().trim(),
      price: _roundMoney(_parseDouble(json['price'])),
      status: json['status']?.toString() == 'Inactive' ? 'Inactive' : 'Active',
      updatedAt: json['updated_at']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'business_id': businessId,
      'name': name,
      'price': price,
      'status': status,
      'updated_at': updatedAt,
    };
  }
}

class ModifierSetModel {
  final int id;
  final String? businessId;
  final String name;
  final int minSelection;
  final int maxSelection;
  final String status;
  final int displayOrder;
  final List<int> productIds;
  final List<int> modifierIds;
  final List<ModifierModel> inlineModifiers;
  final String? updatedAt;

  const ModifierSetModel({
    required this.id,
    this.businessId,
    required this.name,
    this.minSelection = 0,
    this.maxSelection = 1,
    this.status = 'Active',
    this.displayOrder = 0,
    this.productIds = const [],
    this.modifierIds = const [],
    this.inlineModifiers = const [],
    this.updatedAt,
  });

  bool get isActive => status == 'Active';

  String get rulesSummary {
    if (minSelection <= 0) {
      return 'Optional · Max $maxSelection';
    }
    if (minSelection == maxSelection) {
      return 'Required · Select $minSelection';
    }
    return 'Required · $minSelection–$maxSelection';
  }

  factory ModifierSetModel.fromJson(Map<String, dynamic> json) {
    final pIds = <int>[];
    if (json['product_ids'] is List) {
      for (final raw in json['product_ids'] as List) {
        final pid = _parseInt(raw);
        if (pid != null && pid > 0) pIds.add(pid);
      }
    } else if (json['products'] is List) {
      for (final raw in json['products'] as List) {
        if (raw is Map<String, dynamic>) {
          final pid = _parseInt(raw['id'] ?? raw['product_id']);
          if (pid != null && pid > 0) pIds.add(pid);
        }
      }
    }

    final inlineMods = <ModifierModel>[];
    final mIds = <int>[];
    if (json['modifiers'] is List) {
      for (final raw in json['modifiers'] as List) {
        if (raw is Map<String, dynamic>) {
          final mod = ModifierModel.fromJson(raw);
          if (mod.id > 0) {
            inlineMods.add(mod);
            if (!mIds.contains(mod.id)) mIds.add(mod.id);
          }
        }
      }
    }
    if (json['modifier_ids'] is List) {
      mIds.clear();
      for (final raw in json['modifier_ids'] as List) {
        final mid = _parseInt(raw);
        if (mid != null && mid > 0) mIds.add(mid);
      }
    }

    final rawMin = _parseInt(json['min_selection']) ?? 0;
    final rawMax = _parseInt(json['max_selection']) ?? 1;

    return ModifierSetModel(
      id: _parseInt(json['id']) ?? 0,
      businessId: json['business_id']?.toString(),
      name: (json['name'] ?? '').toString().trim(),
      minSelection: rawMin < 0 ? 0 : rawMin,
      maxSelection: rawMax < 1 ? 1 : (rawMax < rawMin ? rawMin : rawMax),
      status: json['status']?.toString() == 'Inactive' ? 'Inactive' : 'Active',
      displayOrder: _parseInt(json['display_order']) ?? 0,
      productIds: List<int>.unmodifiable(pIds),
      modifierIds: List<int>.unmodifiable(mIds),
      inlineModifiers: List<ModifierModel>.unmodifiable(inlineMods),
      updatedAt: json['updated_at']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'business_id': businessId,
      'name': name,
      'min_selection': minSelection,
      'max_selection': maxSelection,
      'status': status,
      'display_order': displayOrder,
      'product_ids': productIds,
      'modifier_ids': modifierIds,
      if (inlineModifiers.isNotEmpty)
        'modifiers': inlineModifiers.map((m) => m.toJson()).toList(),
      'updated_at': updatedAt,
    };
  }
}

class ResolvedModifierSet {
  final ModifierSetModel modifierSet;
  final List<ModifierModel> modifiers;

  const ResolvedModifierSet({
    required this.modifierSet,
    required this.modifiers,
  });

  int get id => modifierSet.id;
  String get name => modifierSet.name;
  int get minSelection => modifierSet.minSelection;
  int get maxSelection => modifierSet.maxSelection;
  String get rulesSummary => modifierSet.rulesSummary;
}

class SelectedModifierEntry {
  final int? modifierSetId;
  final String? modifierSetName;
  final int? modifierId;
  final String modifierName;
  final double unitPrice;
  final double? originalUnitPrice;
  final int quantity;
  final int? includedProductId;
  final String? includedProductName;
  final double? includedProductPrice;

  const SelectedModifierEntry({
    this.modifierSetId,
    this.modifierSetName,
    this.modifierId,
    required this.modifierName,
    required this.unitPrice,
    this.originalUnitPrice,
    this.quantity = 1,
    this.includedProductId,
    this.includedProductName,
    this.includedProductPrice,
  });

  double get totalPerParentUnit => _roundMoney(unitPrice * quantity);

  double get effectiveOriginalUnitPrice => originalUnitPrice ?? unitPrice;

  String get formattedLabel =>
      quantity > 1 ? '$modifierName x$quantity' : modifierName;

  SelectedModifierEntry copyWith({
    int? modifierSetId,
    String? modifierSetName,
    int? modifierId,
    String? modifierName,
    double? unitPrice,
    double? originalUnitPrice,
    int? quantity,
    int? includedProductId,
    String? includedProductName,
    double? includedProductPrice,
  }) {
    return SelectedModifierEntry(
      modifierSetId: modifierSetId ?? this.modifierSetId,
      modifierSetName: modifierSetName ?? this.modifierSetName,
      modifierId: modifierId ?? this.modifierId,
      modifierName: modifierName ?? this.modifierName,
      unitPrice: unitPrice ?? this.unitPrice,
      originalUnitPrice: originalUnitPrice ?? this.originalUnitPrice,
      quantity: quantity ?? this.quantity,
      includedProductId: includedProductId ?? this.includedProductId,
      includedProductName: includedProductName ?? this.includedProductName,
      includedProductPrice: includedProductPrice ?? this.includedProductPrice,
    );
  }

  factory SelectedModifierEntry.fromJson(Map<String, dynamic> json) {
    final q = _parseInt(json['quantity']) ?? 1;
    return SelectedModifierEntry(
      modifierSetId: _parseInt(json['modifier_set_id']),
      modifierSetName: json['modifier_set_name']?.toString(),
      modifierId: _parseInt(json['modifier_id']),
      modifierName: (json['modifier_name'] ?? json['name'] ?? '').toString().trim(),
      unitPrice: _roundMoney(_parseDouble(json['unit_price'] ?? json['price'])),
      originalUnitPrice: json['original_unit_price'] != null
          ? _roundMoney(_parseDouble(json['original_unit_price']))
          : null,
      quantity: q < 1 ? 1 : q,
      includedProductId: _parseInt(json['included_product_id']),
      includedProductName: json['included_product_name']?.toString(),
      includedProductPrice: json['included_product_price'] != null
          ? _roundMoney(_parseDouble(json['included_product_price']))
          : null,
    );
  }

  Map<String, dynamic> toOrderJson() {
    return {
      if (modifierSetId != null) 'modifier_set_id': modifierSetId,
      if (modifierSetName != null) 'modifier_set_name': modifierSetName,
      if (modifierId != null) 'modifier_id': modifierId,
      'modifier_name': modifierName,
      'unit_price': unitPrice,
      if (originalUnitPrice != null) ...{
        'original_unit_price': originalUnitPrice,
        'override_unit_price': unitPrice,
      },
      'quantity': quantity,
      if (includedProductId != null) 'included_product_id': includedProductId,
      if (includedProductName != null) 'included_product_name': includedProductName,
      if (includedProductPrice != null) 'included_product_price': includedProductPrice,
    };
  }
}

class SelectedComboItemConfig {
  final ProductModel includedProduct;
  final List<SelectedModifierEntry> selectedModifiers;

  const SelectedComboItemConfig({
    required this.includedProduct,
    this.selectedModifiers = const [],
  });

  SelectedComboItemConfig copyWith({
    ProductModel? includedProduct,
    List<SelectedModifierEntry>? selectedModifiers,
  }) {
    return SelectedComboItemConfig(
      includedProduct: includedProduct ?? this.includedProduct,
      selectedModifiers: selectedModifiers ?? this.selectedModifiers,
    );
  }

  double get modifiersTotal => _roundMoney(
        selectedModifiers.fold(0.0, (sum, m) => sum + m.totalPerParentUnit),
      );

  Map<String, dynamic> toOrderJson() {
    return {
      'included_product_id': includedProduct.id,
      'included_product_name': includedProduct.name,
      'included_product_price': includedProduct.price,
      'modifiers': selectedModifiers.map((m) => m.toOrderJson()).toList(),
    };
  }
}

class ModifierSyncBundle {
  final List<ModifierModel> modifiers;
  final List<ModifierSetModel> modifierSets;
  final String? serverTime;

  const ModifierSyncBundle({
    this.modifiers = const [],
    this.modifierSets = const [],
    this.serverTime,
  });
}
