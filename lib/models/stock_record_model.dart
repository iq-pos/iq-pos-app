import '../constants/app_constants.dart';
import 'product_model.dart';
import 'product_variation_model.dart';

/// Canonical stock entry backed by the centralized `stocks` table
/// (both backend MySQL `stocks` and local SQLite `stocks`).
class StockRecord {
  final String businessId;
  final int locationId;
  final int productId;
  final int? variationId;
  final String productName;
  final String? variationLabel;
  final String? sku;
  final String? barcode;
  final int? categoryId;
  final String? categoryName;
  final String? imageUrl;
  final String productType;
  final double price;
  final bool trackStock;
  final bool hasStockRecord;
  final int? stock;
  final String stockStatus;
  final String availabilityStatus;
  final bool hasAvailabilityStatus;
  final String status;
  final String? updatedAt;

  const StockRecord({
    this.businessId = '',
    this.locationId = 0,
    required this.productId,
    this.variationId,
    this.productName = '',
    this.variationLabel,
    this.sku,
    this.barcode,
    this.categoryId,
    this.categoryName,
    this.imageUrl,
    this.productType = 'normal',
    this.price = 0.0,
    this.trackStock = false,
    this.hasStockRecord = false,
    this.stock,
    this.stockStatus = 'InStock',
    this.availabilityStatus = 'InStock',
    this.hasAvailabilityStatus = false,
    this.status = 'Active',
    this.updatedAt,
  });

  static String scopeKey(int productId, {int? variationId}) =>
      '$productId:${(variationId != null && variationId > 0) ? variationId : 0}';

  String get key => scopeKey(productId, variationId: variationId);

  String get displayName =>
      (variationLabel != null && variationLabel!.trim().isNotEmpty)
          ? '$productName ($variationLabel)'
          : productName;

  bool get isOutOfStock =>
      availabilityStatus == 'OutOfStock' ||
      stockStatus == 'OutOfStock' ||
      (trackStock && (!hasStockRecord || (stock ?? 0) <= 0));

  factory StockRecord.fromJson(Map<String, dynamic> json) {
    final trackRaw = json['track_stock'];
    final trackStock = trackRaw == true ||
        trackRaw == 1 ||
        trackRaw == '1' ||
        trackRaw?.toString().toLowerCase() == 'true';
    final rawVid = json['variation_id'];
    final parsedVid = rawVid != null ? AppConstants.parseInt(rawVid) : 0;
    final rawStock = json['stock'];
    final parsedStock = rawStock != null ? AppConstants.parseInt(rawStock) : null;
    final hasRecordRaw = json['has_stock_record'];
    final hasRecord = hasRecordRaw != null
        ? (hasRecordRaw == true || hasRecordRaw == 1 || hasRecordRaw == '1')
        : (rawStock != null);
    final rawAvail = json['availability_status']?.toString().trim();
    final hasAvail = rawAvail == 'InStock' || rawAvail == 'OutOfStock';
    final rawStatus = json['stock_status']?.toString().trim();
    final derivedStatus = trackStock && (!hasRecord || (parsedStock ?? 0) <= 0)
        ? 'OutOfStock'
        : 'InStock';
    final effectiveStatus = (rawAvail == 'OutOfStock' || rawStatus == 'OutOfStock')
        ? 'OutOfStock'
        : (rawStatus == 'InStock' ? 'InStock' : derivedStatus);
    final effectiveAvail = hasAvail
        ? rawAvail!
        : ((rawStatus == 'OutOfStock' && (!trackStock || (parsedStock ?? 0) > 0))
            ? 'OutOfStock'
            : 'InStock');

    return StockRecord(
      businessId: json['business_id']?.toString() ?? '',
      locationId: AppConstants.parseInt(json['location_id']),
      productId: AppConstants.parseInt(json['product_id']),
      variationId: parsedVid > 0 ? parsedVid : null,
      productName: json['product_name']?.toString() ?? '',
      variationLabel: json['variation_label']?.toString(),
      sku: json['sku']?.toString(),
      barcode: json['barcode']?.toString(),
      categoryId:
          json['category_id'] != null ? AppConstants.parseInt(json['category_id']) : null,
      categoryName: json['category_name']?.toString(),
      imageUrl: json['image_url']?.toString(),
      productType: json['product_type']?.toString() ?? 'normal',
      price: AppConstants.parseDouble(json['price']),
      trackStock: trackStock,
      hasStockRecord: hasRecord,
      stock: parsedStock,
      stockStatus: effectiveStatus,
      availabilityStatus: effectiveAvail,
      hasAvailabilityStatus: hasAvail,
      status: json['status']?.toString() ?? 'Active',
      updatedAt: json['updated_at']?.toString(),
    );
  }

  StockRecord copyWith({
    bool? trackStock,
    bool? hasStockRecord,
    int? stock,
    String? stockStatus,
    String? availabilityStatus,
    bool? hasAvailabilityStatus,
    String? updatedAt,
  }) {
    final nextTrack = trackStock ?? this.trackStock;
    final nextHas = hasStockRecord ?? this.hasStockRecord;
    final nextStock = stock ?? this.stock;
    final nextAvail = availabilityStatus ?? this.availabilityStatus;
    final nextHasAvail = hasAvailabilityStatus ?? this.hasAvailabilityStatus;
    final derived = nextTrack && (!nextHas || (nextStock ?? 0) <= 0)
        ? 'OutOfStock'
        : 'InStock';
    final nextStatus = stockStatus ??
        (nextAvail == 'OutOfStock' ? 'OutOfStock' : derived);
    return StockRecord(
      businessId: businessId,
      locationId: locationId,
      productId: productId,
      variationId: variationId,
      productName: productName,
      variationLabel: variationLabel,
      sku: sku,
      barcode: barcode,
      categoryId: categoryId,
      categoryName: categoryName,
      imageUrl: imageUrl,
      productType: productType,
      price: price,
      trackStock: nextTrack,
      hasStockRecord: nextHas,
      stock: nextStock,
      stockStatus: nextStatus,
      availabilityStatus: nextAvail,
      hasAvailabilityStatus: nextHasAvail,
      status: status,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class StockValidationInsufficientItem {
  final int productId;
  final int? variationId;
  final String productName;
  final String? variationLabel;
  final String? sku;
  final int requestedStock;
  final int availableStock;
  final String reason;

  const StockValidationInsufficientItem({
    required this.productId,
    this.variationId,
    required this.productName,
    this.variationLabel,
    this.sku,
    required this.requestedStock,
    required this.availableStock,
    required this.reason,
  });

  String get displayName =>
      (variationLabel != null && variationLabel!.trim().isNotEmpty)
          ? '$productName ($variationLabel)'
          : productName;

  factory StockValidationInsufficientItem.fromJson(Map<String, dynamic> json) {
    final rawVid = json['variation_id'];
    final vid = rawVid != null ? AppConstants.parseInt(rawVid) : 0;
    return StockValidationInsufficientItem(
      productId: AppConstants.parseInt(json['product_id']),
      variationId: vid > 0 ? vid : null,
      productName: json['product_name']?.toString() ??
          'Product #${AppConstants.parseInt(json['product_id'])}',
      variationLabel: json['variation_label']?.toString(),
      sku: json['sku']?.toString(),
      requestedStock: AppConstants.parseInt(
        json['requested_stock'] ?? json['requested_qty'] ?? json['stock'],
      ),
      availableStock: AppConstants.parseInt(json['available_stock']),
      reason: json['reason']?.toString() ?? 'INSUFFICIENT_STOCK',
    );
  }
}

class StockValidationResult {
  final bool valid;
  final bool apiSkipped;
  final String? code;
  final String? message;
  final List<StockValidationInsufficientItem> insufficientItems;

  const StockValidationResult({
    required this.valid,
    this.apiSkipped = false,
    this.code,
    this.message,
    this.insufficientItems = const [],
  });
}

/// Unified stock row model used by POS Stock Management UI & Analytics so
/// both standard products and individual variations are rendered and updated
/// directly against the centralized `stocks` table.
class StockCatalogItem {
  final ProductModel product;
  final ProductVariationModel? variation;
  final bool trackStock;
  final bool hasStockRecord;
  final int? stock;
  final String stockStatus;
  final String availabilityStatus;
  final double price;
  final String? sku;
  final String? barcode;
  final String status;

  const StockCatalogItem({
    required this.product,
    this.variation,
    required this.trackStock,
    required this.hasStockRecord,
    this.stock,
    this.stockStatus = 'InStock',
    this.availabilityStatus = 'InStock',
    required this.price,
    this.sku,
    this.barcode,
    this.status = 'Active',
  });

  bool get isManuallyOutOfStock => availabilityStatus == 'OutOfStock';

  int get productId => product.id;
  int? get variationId => variation?.id;
  bool get isVariation => variation != null;
  String get variationLabel => variation?.combinationLabel ?? '';
  String get displayName =>
      (isVariation && variationLabel.trim().isNotEmpty)
          ? '${product.name} ($variationLabel)'
          : product.name;
  String get scopeKey =>
      StockRecord.scopeKey(productId, variationId: variationId);
  int get effectiveStock => stock ?? 0;
}
