import '../constants/app_constants.dart';

/// Represents a Printer Group configured in the Admin Panel or synchronized to POS.
class PrinterGroupModel {
  final int id;
  final String businessId;
  final String name;
  final String assignmentType; // 'Category' | 'Product'
  final List<int> categoryIds;
  final List<int> productIds;
  final List<String> categoryNames;
  final List<String> productNames;
  final String? description;

  const PrinterGroupModel({
    required this.id,
    this.businessId = '100',
    required this.name,
    this.assignmentType = 'Category',
    this.categoryIds = const [],
    this.productIds = const [],
    this.categoryNames = const [],
    this.productNames = const [],
    this.description,
  });

  bool get isCategoryBased => assignmentType == 'Category';
  bool get isProductBased => assignmentType == 'Product';

  bool get hasItemFilter {
    final type = assignmentType.trim().toLowerCase();
    return (type == 'category' && categoryIds.isNotEmpty) ||
        (type == 'product' && productIds.isNotEmpty);
  }

  int get itemCount => isCategoryBased ? categoryIds.length : productIds.length;

  String get summaryLabel {
    if (isCategoryBased) {
      if (categoryIds.isEmpty) return 'All Categories (Default)';
      return '${categoryIds.length} Categor${categoryIds.length == 1 ? 'y' : 'ies'}';
    } else {
      if (productIds.isEmpty) return 'All Products (Default)';
      return '${productIds.length} Product${productIds.length == 1 ? '' : 's'}';
    }
  }

  factory PrinterGroupModel.fromJson(Map<String, dynamic> json) {
    List<int> parseIds(dynamic raw) {
      if (raw == null) return const [];
      if (raw is List) {
        return raw.map((e) => AppConstants.parseInt(e)).where((e) => e > 0).toList();
      }
      return const [];
    }

    List<String> parseStrings(dynamic raw) {
      if (raw == null) return const [];
      if (raw is List) {
        return raw.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
      }
      return const [];
    }

    return PrinterGroupModel(
      id: AppConstants.parseInt(json['id']),
      businessId: json['business_id']?.toString() ?? '100',
      name: (json['name'] as String? ?? '').trim(),
      assignmentType: (json['assignment_type'] as String? ?? 'Category').trim(),
      categoryIds: parseIds(json['category_ids']),
      productIds: parseIds(json['product_ids']),
      categoryNames: parseStrings(json['category_names']),
      productNames: parseStrings(json['product_names']),
      description: json['description'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'business_id': businessId,
    'name': name,
    'assignment_type': assignmentType,
    'category_ids': categoryIds,
    'product_ids': productIds,
    'category_names': categoryNames,
    'product_names': productNames,
    'description': description,
  };
}
