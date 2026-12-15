import 'product_model.dart';

/// One selectable value belonging to a variation attribute (e.g. Small, Black).
class VariationOptionModel {
  final int attributeId;
  final String attributeName;
  final int optionId;
  final String optionName;
  final String? colorHex;
  final int displayOrder;
  final String status;

  const VariationOptionModel({
    required this.attributeId,
    this.attributeName = '',
    required this.optionId,
    required this.optionName,
    this.colorHex,
    this.displayOrder = 0,
    this.status = 'Active',
  });

  factory VariationOptionModel.fromJson(Map<String, dynamic> json) {
    final attrId = _parseInt(json['attribute_id']);
    final optId = _parseInt(json['option_id'] ?? json['id']);
    return VariationOptionModel(
      attributeId: attrId,
      attributeName: json['attribute_name']?.toString() ?? '',
      optionId: optId,
      optionName: (json['option_name'] ?? json['name'] ?? '').toString(),
      colorHex: json['color_hex']?.toString().trim().isNotEmpty == true
          ? json['color_hex'].toString().trim()
          : null,
      displayOrder: _parseInt(json['display_order']),
      status: json['status']?.toString() == 'Inactive' ? 'Inactive' : 'Active',
    );
  }

  Map<String, dynamic> toJson() => {
        'attribute_id': attributeId,
        'attribute_name': attributeName,
        'option_id': optionId,
        'id': optionId,
        'option_name': optionName,
        'name': optionName,
        'color_hex': colorHex,
        'display_order': displayOrder,
        'status': status,
      };

  static int _parseInt(dynamic v) {
    if (v is int) return v;
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }
}

/// Reusable business-level variation attribute (e.g. Size, Colour).
class VariationAttributeModel {
  final int id;
  final String? businessId;
  final String name;
  final int displayOrder;
  final String status;
  final int linkedProductCount;
  final List<VariationOptionModel> options;

  const VariationAttributeModel({
    required this.id,
    this.businessId,
    required this.name,
    this.displayOrder = 0,
    this.status = 'Active',
    this.linkedProductCount = 0,
    this.options = const [],
  });

  factory VariationAttributeModel.fromJson(Map<String, dynamic> json) {
    final rawOpts = json['options'];
    final opts = rawOpts is List
        ? rawOpts
            .whereType<Map>()
            .map((o) => VariationOptionModel.fromJson(Map<String, dynamic>.from(o)))
            .toList(growable: false)
        : const <VariationOptionModel>[];
    final attrId = _parseInt(json['attribute_id'] ?? json['id']);
    return VariationAttributeModel(
      id: attrId,
      businessId: json['business_id']?.toString(),
      name: (json['name'] ?? '').toString(),
      displayOrder: _parseInt(json['display_order']),
      status: json['status']?.toString() == 'Inactive' ? 'Inactive' : 'Active',
      linkedProductCount: _parseInt(json['linked_product_count']),
      options: opts
          .map(
            (o) => VariationOptionModel(
              attributeId: o.attributeId > 0 ? o.attributeId : attrId,
              attributeName: o.attributeName.isNotEmpty
                  ? o.attributeName
                  : (json['name'] ?? '').toString(),
              optionId: o.optionId,
              optionName: o.optionName,
              colorHex: o.colorHex,
              displayOrder: o.displayOrder,
              status: o.status,
            ),
          )
          .toList(growable: false),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'attribute_id': id,
        'business_id': businessId,
        'name': name,
        'display_order': displayOrder,
        'status': status,
        'linked_product_count': linkedProductCount,
        'options': options.map((o) => o.toJson()).toList(),
      };

  static int _parseInt(dynamic v) {
    if (v is int) return v;
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }
}

/// One purchasable variation combination of a product (e.g. Small - Black).
class ProductVariationModel {
  final int id;
  final int productId;
  final String variationKey;
  final String combinationLabel;
  final String sku;
  final String? barcode;
  final double price;
  final bool trackStock;
  final int? stock;
  final String stockStatus;
  final String status;
  final bool isDefault;
  final List<VariationOptionModel> options;

  const ProductVariationModel({
    required this.id,
    this.productId = 0,
    required this.variationKey,
    required this.combinationLabel,
    required this.sku,
    this.barcode,
    required this.price,
    this.trackStock = false,
    this.stock,
    this.stockStatus = 'InStock',
    this.status = 'Active',
    this.isDefault = false,
    this.options = const [],
  });

  factory ProductVariationModel.fromJson(Map<String, dynamic> json) {
    final trackVal = _parseBool(json['track_stock']);
    final parsedStock = json['stock'] != null
        ? (json['stock'] is int
            ? json['stock'] as int
            : int.tryParse(json['stock'].toString()))
        : null;
    final rawOpts = json['options'];
    final opts = rawOpts is List
        ? rawOpts
            .whereType<Map>()
            .map((o) => VariationOptionModel.fromJson(Map<String, dynamic>.from(o)))
            .toList(growable: false)
        : const <VariationOptionModel>[];

    final key = (json['variation_key']?.toString().trim().isNotEmpty == true)
        ? json['variation_key'].toString().trim()
        : buildKey(opts);
    final label = (json['combination_label']?.toString().trim().isNotEmpty == true)
        ? json['combination_label'].toString().trim()
        : opts
            .map((o) => o.optionName)
            .where((s) => s.isNotEmpty)
            .join(' - ');

    return ProductVariationModel(
      id: _parseInt(json['id']),
      productId: _parseInt(json['product_id']),
      variationKey: key,
      combinationLabel: label,
      sku: (json['sku'] ?? '').toString().trim(),
      barcode: json['barcode']?.toString().trim().isNotEmpty == true
          ? json['barcode'].toString().trim()
          : null,
      price: _parseDouble(json['price']),
      trackStock: trackVal,
      stock: trackVal ? (parsedStock ?? 0) : null,
      stockStatus:
          json['stock_status']?.toString() == 'OutOfStock' ? 'OutOfStock' : 'InStock',
      status: json['status']?.toString() == 'Inactive' ? 'Inactive' : 'Active',
      isDefault: _parseBool(json['is_default']),
      options: opts,
    );
  }

  static String buildKey(List<VariationOptionModel> opts) {
    final parts = opts
        .map((o) => '${o.attributeId}:${o.optionId}')
        .toList()
      ..sort();
    return parts.join('|');
  }

  static bool _parseBool(dynamic v) {
    if (v == true || v == 1 || v == '1') return true;
    if (v is String) {
      final s = v.trim().toLowerCase();
      return s == 'true' || s == '1' || s == 'yes' || s == 'on';
    }
    return false;
  }

  static int _parseInt(dynamic v) {
    if (v is int) return v;
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }

  static double _parseDouble(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? 0.0;
  }

  Map<String, dynamic> toJson() => {
        if (id > 0) 'id': id,
        if (productId > 0) 'product_id': productId,
        'variation_key': variationKey,
        'combination_label': combinationLabel,
        'sku': sku,
        'barcode': barcode,
        'price': price,
        'track_stock': trackStock ? 1 : 0,
        'stock': trackStock ? (stock ?? 0) : 0,
        'stock_status': stockStatus,
        'status': status,
        'is_default': isDefault,
        'options': options.map((o) => o.toJson()).toList(),
      };

  ProductVariationModel copyWith({
    int? id,
    int? productId,
    String? variationKey,
    String? combinationLabel,
    String? sku,
    String? barcode,
    double? price,
    bool? trackStock,
    int? stock,
    String? stockStatus,
    String? status,
    bool? isDefault,
    List<VariationOptionModel>? options,
  }) {
    return ProductVariationModel(
      id: id ?? this.id,
      productId: productId ?? this.productId,
      variationKey: variationKey ?? this.variationKey,
      combinationLabel: combinationLabel ?? this.combinationLabel,
      sku: sku ?? this.sku,
      barcode: barcode ?? this.barcode,
      price: price ?? this.price,
      trackStock: trackStock ?? this.trackStock,
      stock: stock ?? this.stock,
      stockStatus: stockStatus ?? this.stockStatus,
      status: status ?? this.status,
      isDefault: isDefault ?? this.isDefault,
      options: options ?? this.options,
    );
  }

  bool get isActive => status == 'Active';
  bool get isOutOfStock => stockStatus == 'OutOfStock' || (trackStock && (stock ?? 0) <= 0);
  bool get isInStock => !isOutOfStock;
  bool get isUnlimited => !trackStock;
  int get availableQuantity => trackStock ? (stock ?? 0) : 999999;
  bool get isSellable => isActive && isInStock && (isUnlimited || (stock ?? 0) > 0);

  String? get scanCode {
    final s = sku.trim();
    if (s.isNotEmpty) return s;
    final b = barcode?.trim();
    if (b != null && b.isNotEmpty) return b;
    return null;
  }

  String get displayLabel => combinationLabel.trim().isNotEmpty
      ? combinationLabel.trim()
      : options.map((o) => o.optionName).where((n) => n.isNotEmpty).join(' - ');
}

/// Pair returned by barcode/SKU scan resolution.
class ProductScanMatch {
  final ProductModel product;
  final ProductVariationModel? matchedVariation;

  const ProductScanMatch({
    required this.product,
    this.matchedVariation,
  });

  bool get isVariationMatch => matchedVariation != null;
}
