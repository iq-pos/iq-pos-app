import '../constants/app_constants.dart';
import '../utils/serving_schedule_helper.dart';
import 'modifier_model.dart';
import 'product_modifier_model.dart';
import 'product_variation_model.dart';

class ProductModel {
  final int id;
  final String name;
  final String? subtitle;
  final int? categoryId;
  final String? categoryName;
  /// The shop's own code for this product — and the value its barcode carries.
  ///
  /// One string does both jobs: a label is generated from the SKU, a scan
  /// reads the SKU back, and the lookup matches on it. Nothing generates a
  /// separate number and nothing rewrites the SKU to make it scannable.
  final String? sku;

  /// A manufacturer's number stored against this product before the SKU became
  /// the barcode.
  ///
  /// Legacy: nothing writes it any more and no form shows it. It is still read
  /// so that a product set up under the old scheme keeps scanning — see
  /// [scanCode], which prefers the SKU and falls back to this.
  final String? barcode;

  final String? brand;
  final double price;
  final String status;

  /// 'InStock' | 'OutOfStock' — availability, toggled from the Inventory list.
  ///
  /// Separate from any quantity: the kitchen marks a dish sold out mid-service
  /// without counting units.
  final String stockStatus;

  /// Whether stock is tracked as a finite count, or infinite/unlimited.
  ///
  /// When false (default): unlimited quantity, no decrement on sale.
  /// When true: requires non-negative integer stock, decrements upon sale.
  final bool trackStock;

  /// Current stock level. Null when [trackStock] is false.
  final int? stock;

  /// Whether per-product sticker labels should print when a USB Label Printer is active.
  /// Stored as `1` (enabled) or `0` (disabled / default OFF) in SQLite.
  final bool labelPrinterEnabled;

  final String? imageUrl;

  /// The local filesystem path where this product's image has been downloaded
  /// and stored during a sync. Null when the product has no image or the sync
  /// has not yet run. When present, the UI reads from this file instead of
  /// fetching from [imageUrl] over the network.
  final String? localImagePath;

  final String productType; // 'normal' | 'modifier' | 'combo'
  final List<ProductModifierModel> modifiers;
  final List<ModifierSetModel> modifierSets;
  final List<ProductModel> comboItems;
  final String? createdAt;
  final String? updatedAt;
  final String? servingStartDate;
  final String? servingEndDate;
  final String? servingStartTime;
  final String? servingEndTime;
  final String? servingDays;
  final int? servingSequence;
  final bool productTaxEnabled;
  final String? productTaxType;
  final int? productTaxId;
  final int? productTaxGroupId;
  final String? productTaxName;
  final double? productTaxPercentage;
  final bool hasVariations;
  final List<VariationAttributeModel> variationAttributes;
  final List<ProductVariationModel> variations;

  ProductModel({
    required this.id,
    required this.name,
    this.subtitle,
    this.categoryId,
    this.categoryName,
    this.sku,
    this.barcode,
    this.brand,
    required this.price,
    this.status = 'Active',
    this.stockStatus = 'InStock',
    this.trackStock = false,
    this.stock,
    this.labelPrinterEnabled = false,
    this.imageUrl,
    this.localImagePath,
    this.productType = 'normal',
    this.modifiers = const [],
    this.modifierSets = const [],
    this.comboItems = const [],
    this.createdAt,
    this.updatedAt,
    this.servingStartDate,
    this.servingEndDate,
    this.servingStartTime,
    this.servingEndTime,
    this.servingDays,
    this.servingSequence,
    this.productTaxEnabled = false,
    this.productTaxType,
    this.productTaxId,
    this.productTaxGroupId,
    this.productTaxName,
    this.productTaxPercentage,
    this.hasVariations = false,
    this.variationAttributes = const [],
    this.variations = const [],
  });

  factory ProductModel.fromJson(Map<String, dynamic> json) {
    final trackStockVal = json['track_stock'] == true ||
        json['track_stock'] == 1 ||
        json['track_stock'] == '1' ||
        json['track_stock'] == 'true';
    final rawLabelVal = json['label_printer_enabled'];
    final labelPrinterVal = rawLabelVal == true ||
        rawLabelVal == 1 ||
        rawLabelVal == '1' ||
        (rawLabelVal is String &&
            const {'true', '1', 'enable', 'enabled'}
                .contains(rawLabelVal.trim().toLowerCase()));
    final parsedStock = json['stock'] != null
        ? (json['stock'] is int
            ? json['stock'] as int
            : int.tryParse(json['stock'].toString()))
        : null;

    return ProductModel(
      id: json['id'] is int ? json['id'] : int.parse(json['id'].toString()),
      name: json['name'] as String? ?? '',
      subtitle: json['subtitle'] as String?,
      categoryId: json['category_id'] != null
          ? (json['category_id'] is int
              ? json['category_id']
              : int.tryParse(json['category_id'].toString()))
          : null,
      categoryName: json['category_name'] as String?,
      sku: json['sku'] as String?,
      barcode: json['barcode']?.toString(),
      brand: json['brand'] as String?,
      price: json['price'] != null
          ? (json['price'] is num
              ? (json['price'] as num).toDouble()
              : double.tryParse(json['price'].toString()) ?? 0.0)
          : 0.0,
      status: json['status'] as String? ?? 'Active',
      // Products created before availability existed come back null, and the
      // safe reading of "unknown" is sellable — not hidden from the menu.
      stockStatus: json['stock_status'] as String? ?? 'InStock',
      trackStock: trackStockVal,
      stock: trackStockVal ? (parsedStock ?? 0) : null,
      labelPrinterEnabled: labelPrinterVal,
      imageUrl: json['image_url'] as String?,
      localImagePath: json['local_image_path'] as String?,
      productType: json['product_type'] as String? ?? 'normal',
      modifiers: json['modifiers'] != null && json['modifiers'] is List
          ? (json['modifiers'] as List)
              .map((m) => ProductModifierModel.fromJson(m as Map<String, dynamic>))
              .toList()
          : [],
      modifierSets: json['modifier_sets'] != null && json['modifier_sets'] is List
          ? (json['modifier_sets'] as List)
              .whereType<Map>()
              .map((s) => ModifierSetModel.fromJson(Map<String, dynamic>.from(s)))
              .toList()
          : [],
      comboItems: json['combo_items'] != null && json['combo_items'] is List
          ? (json['combo_items'] as List)
              .map((c) => ProductModel.fromJson(c as Map<String, dynamic>))
              .toList()
          : [],
      createdAt: json['created_at'] as String?,
      updatedAt: json['updated_at'] as String?,
      servingStartDate: ServingScheduleHelper.normalizeDateYmd(json['serving_start_date']),
      servingEndDate: ServingScheduleHelper.normalizeDateYmd(json['serving_end_date']),
      servingStartTime: ServingScheduleHelper.normalizeTimeHms(json['serving_start_time']),
      servingEndTime: ServingScheduleHelper.normalizeTimeHms(json['serving_end_time']),
      servingDays: ServingScheduleHelper.normalizeDaysCsv(json['serving_days']),
      servingSequence: ServingScheduleHelper.normalizeSequence(json['serving_sequence']),
      productTaxEnabled: _parseBoolFlag(json['product_tax_enabled']),
      productTaxType: json['product_tax_type']?.toString().trim().isNotEmpty == true
          ? json['product_tax_type'].toString().trim()
          : null,
      productTaxId: _parsePosInt(json['product_tax_id']),
      productTaxGroupId: _parsePosInt(json['product_tax_group_id']),
      productTaxName: json['product_tax_name']?.toString().trim().isNotEmpty == true
          ? json['product_tax_name'].toString().trim()
          : null,
      productTaxPercentage: json['product_tax_percentage'] != null
          ? double.tryParse(json['product_tax_percentage'].toString())
          : null,
      hasVariations: _parseBoolFlag(json['has_variations']) ||
          (json['variations'] is List && (json['variations'] as List).isNotEmpty),
      variationAttributes: json['variation_attributes'] is List
          ? (json['variation_attributes'] as List)
              .whereType<Map>()
              .map((a) => VariationAttributeModel.fromJson(Map<String, dynamic>.from(a)))
              .toList()
          : const [],
      variations: json['variations'] is List
          ? (json['variations'] as List)
              .whereType<Map>()
              .map((v) => ProductVariationModel.fromJson(Map<String, dynamic>.from(v)))
              .toList()
          : const [],
    );
  }

  static bool _parseBoolFlag(dynamic v) {
    if (v == true || v == 1 || v == '1') return true;
    if (v is String) {
      final s = v.trim().toLowerCase();
      return s == 'true' || s == '1' || s == 'yes' || s == 'on' || s == 'enabled';
    }
    return false;
  }

  static int? _parsePosInt(dynamic v) {
    if (v == null) return null;
    final parsed = v is int ? v : int.tryParse(v.toString());
    return (parsed != null && parsed > 0) ? parsed : null;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'subtitle': subtitle,
      'category_id': categoryId,
      'category_name': categoryName,
      'sku': sku,
      'barcode': barcode,
      'brand': brand,
      'price': price,
      'status': status,
      'stock_status': stockStatus,
      'track_stock': trackStock ? 1 : 0,
      'stock': stock,
      'label_printer_enabled': labelPrinterEnabled ? 1 : 0,
      'image_url': imageUrl,
      'local_image_path': localImagePath,
      'product_type': productType,
      'modifiers': modifiers.map((m) => m.toJson()).toList(),
      'modifier_sets': modifierSets.map((s) => s.toJson()).toList(),
      'combo_items': comboItems.map((c) => c.toJson()).toList(),
      'created_at': createdAt,
      'updated_at': updatedAt,
      'serving_start_date': servingStartDate,
      'serving_end_date': servingEndDate,
      'serving_start_time': servingStartTime,
      'serving_end_time': servingEndTime,
      'serving_days': servingDays,
      'serving_sequence': servingSequence,
      'product_tax_enabled': productTaxEnabled ? 1 : 0,
      'product_tax_type': productTaxType,
      'product_tax_id': productTaxId,
      'product_tax_group_id': productTaxGroupId,
      'product_tax_name': productTaxName,
      'product_tax_percentage': productTaxPercentage,
      'has_variations': hasVariations ? 1 : 0,
      'variation_attributes': variationAttributes.map((a) => a.toJson()).toList(),
      'variations': variations.map((v) => v.toJson()).toList(),
    };
  }

  ProductModel copyWith({
    int? id,
    String? name,
    String? subtitle,
    int? categoryId,
    String? categoryName,
    String? sku,
    String? barcode,
    String? brand,
    double? price,
    String? status,
    String? stockStatus,
    bool? trackStock,
    int? stock,
    bool? labelPrinterEnabled,
    String? imageUrl,
    String? localImagePath,
    String? productType,
    List<ProductModifierModel>? modifiers,
    List<ModifierSetModel>? modifierSets,
    List<ProductModel>? comboItems,
    String? createdAt,
    String? updatedAt,
    String? servingStartDate,
    String? servingEndDate,
    String? servingStartTime,
    String? servingEndTime,
    String? servingDays,
    int? servingSequence,
    bool clearServingSchedule = false,
    bool? productTaxEnabled,
    String? productTaxType,
    int? productTaxId,
    int? productTaxGroupId,
    String? productTaxName,
    double? productTaxPercentage,
    bool clearProductTax = false,
    bool? hasVariations,
    List<VariationAttributeModel>? variationAttributes,
    List<ProductVariationModel>? variations,
  }) {
    return ProductModel(
      id: id ?? this.id,
      name: name ?? this.name,
      subtitle: subtitle ?? this.subtitle,
      categoryId: categoryId ?? this.categoryId,
      categoryName: categoryName ?? this.categoryName,
      sku: sku ?? this.sku,
      barcode: barcode ?? this.barcode,
      brand: brand ?? this.brand,
      price: price ?? this.price,
      status: status ?? this.status,
      stockStatus: stockStatus ?? this.stockStatus,
      trackStock: trackStock ?? this.trackStock,
      stock: stock ?? this.stock,
      labelPrinterEnabled: labelPrinterEnabled ?? this.labelPrinterEnabled,
      imageUrl: imageUrl ?? this.imageUrl,
      localImagePath: localImagePath ?? this.localImagePath,
      productType: productType ?? this.productType,
      modifiers: modifiers ?? this.modifiers,
      modifierSets: modifierSets ?? this.modifierSets,
      comboItems: comboItems ?? this.comboItems,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      servingStartDate: clearServingSchedule ? null : (servingStartDate ?? this.servingStartDate),
      servingEndDate: clearServingSchedule ? null : (servingEndDate ?? this.servingEndDate),
      servingStartTime: clearServingSchedule ? null : (servingStartTime ?? this.servingStartTime),
      servingEndTime: clearServingSchedule ? null : (servingEndTime ?? this.servingEndTime),
      servingDays: clearServingSchedule ? null : (servingDays ?? this.servingDays),
      servingSequence: clearServingSchedule ? null : (servingSequence ?? this.servingSequence),
      productTaxEnabled: clearProductTax ? false : (productTaxEnabled ?? this.productTaxEnabled),
      productTaxType: clearProductTax ? null : (productTaxType ?? this.productTaxType),
      productTaxId: clearProductTax ? null : (productTaxId ?? this.productTaxId),
      productTaxGroupId: clearProductTax ? null : (productTaxGroupId ?? this.productTaxGroupId),
      productTaxName: clearProductTax ? null : (productTaxName ?? this.productTaxName),
      productTaxPercentage: clearProductTax ? null : (productTaxPercentage ?? this.productTaxPercentage),
      hasVariations: hasVariations ?? this.hasVariations,
      variationAttributes: variationAttributes ?? this.variationAttributes,
      variations: variations ?? this.variations,
    );
  }

  String? get productTaxBadgeLabel {
    if (!productTaxEnabled) return null;
    final pct = productTaxPercentage ?? 0.0;
    final pctStr = pct == pct.roundToDouble()
        ? pct.toStringAsFixed(0)
        : pct.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
    final label = productTaxName?.trim();
    if (pct <= 0.0) {
      return label != null && label.isNotEmpty ? '$label (0%)' : 'Exempt (0%)';
    }
    return label != null && label.isNotEmpty ? '$label ($pctStr%)' : 'Tax $pctStr%';
  }

  bool get isActive => status == 'Active';
  bool get isOutOfStock => stockStatus == 'OutOfStock' || (trackStock && (stock ?? 0) <= 0);
  bool get isInStock => !isOutOfStock;
  bool get isUnlimited => !trackStock;
  int get availableQuantity => trackStock ? (stock ?? 0) : 999999;

  /// Absolute network URL resolved against AppConstants.baseUrl.
  String? get resolvedImageUrl => AppConstants.resolveImageUrl(imageUrl);

  /// Whether this product may be added to a cart.
  ///
  /// Must be active and in stock (and if tracked, stock must be > 0).
  bool get isSellable => isActive && isInStock && (isUnlimited || (stock ?? 0) > 0);

  /// The value this product's barcode carries, and the value a scan of it
  /// comes back as.
  ///
  /// The SKU, whenever there is one. [barcode] is the fallback for products
  /// set up before the SKU became the barcode; it is never preferred, because
  /// the SKU is what every label printed from now on will hold.
  ///
  /// Null means the product cannot be scanned at all — give it a SKU.
  String? get scanCode {
    final code = sku?.trim();
    if (code != null && code.isNotEmpty) return code;

    final legacy = barcode?.trim();
    if (legacy != null && legacy.isNotEmpty) return legacy;
    return null;
  }

  /// Whether a scanner can find this product.
  bool get isScannable => scanCode != null;

  bool get isNormal => productType == 'normal';
  bool get isModifier => productType == 'modifier';
  bool get isCombo => productType == 'combo';

  bool get hasVariationOptions => hasVariations && variations.isNotEmpty;

  List<ProductVariationModel> get activeVariations =>
      variations.where((v) => v.isActive).toList(growable: false);

  ProductVariationModel? get defaultVariation {
    if (variations.isEmpty) return null;
    for (final v in variations) {
      if (v.isDefault && v.isSellable) return v;
    }
    for (final v in variations) {
      if (v.isDefault && v.isActive) return v;
    }
    for (final v in variations) {
      if (v.isSellable) return v;
    }
    for (final v in variations) {
      if (v.isActive) return v;
    }
    return variations.first;
  }

  double get minVariationPrice {
    final active = activeVariations;
    final list = active.isNotEmpty ? active : variations;
    if (list.isEmpty) return price;
    var min = list.first.price;
    for (final v in list.skip(1)) {
      if (v.price < min) min = v.price;
    }
    return min;
  }

  double get maxVariationPrice {
    final active = activeVariations;
    final list = active.isNotEmpty ? active : variations;
    if (list.isEmpty) return price;
    var max = list.first.price;
    for (final v in list.skip(1)) {
      if (v.price > max) max = v.price;
    }
    return max;
  }

  ProductVariationModel? findVariationById(int? variationId) {
    if (variationId == null || variationId <= 0) return null;
    for (final v in variations) {
      if (v.id == variationId) return v;
    }
    return null;
  }

  ProductVariationModel? findVariationByScanCode(String code) {
    final wanted = code.trim().toLowerCase();
    if (wanted.isEmpty) return null;
    for (final v in variations) {
      if (v.sku.trim().toLowerCase() == wanted) return v;
    }
    for (final v in variations) {
      if ((v.barcode ?? '').trim().toLowerCase() == wanted) return v;
    }
    return null;
  }

  bool get hasServingSchedule =>
      servingStartDate != null ||
      servingEndDate != null ||
      servingStartTime != null ||
      servingEndTime != null ||
      servingDays != null ||
      servingSequence != null;

  bool isAvailableByServingSchedule([DateTime? now]) =>
      ServingScheduleHelper.isProductAvailableAt(this, now);
}

class InventoryStats {
  final int totalProducts;
  final int totalCategories;
  final int activeItems;

  InventoryStats({
    this.totalProducts = 0,
    this.totalCategories = 0,
    this.activeItems = 0,
  });

  factory InventoryStats.fromJson(Map<String, dynamic> json) {
    return InventoryStats(
      totalProducts: json['totalProducts'] is int
          ? json['totalProducts']
          : int.tryParse(json['totalProducts']?.toString() ?? '0') ?? 0,
      totalCategories: json['totalCategories'] is int
          ? json['totalCategories']
          : int.tryParse(json['totalCategories']?.toString() ?? '0') ?? 0,
      activeItems: json['activeItems'] is int
          ? json['activeItems']
          : int.tryParse(json['activeItems']?.toString() ?? '0') ?? 0,
    );
  }
}
