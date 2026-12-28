import 'dart:convert';

/// Represents the active module configuration and profile details of a business.
///
/// Quick Sale must always remain enabled and locked (returns true).
/// The other 6 modules (Dine-In, Analytics Dashboard, Printers, Barcode,
/// Email Configuration, Stock Management) reflect the combined permissions
/// of Super Admin and Customer Admin.
class BusinessModuleConfig {
  final String businessId;
  final int locationId;
  final String companyName;
  final String industry;
  final String ownerName;
  final String email;
  final String phone;
  final String status;
  final String address;
  final String addrLine1;
  final String addrLine2;
  final String logoPath;
  final String logoUrl;
  final bool moduleDineIn;
  final bool moduleQuickSale; // strictly always true
  final bool moduleAnalyticsDashboard;
  final bool modulePrinters;
  final bool moduleBarcode;
  final bool moduleEmailConfiguration;
  final bool moduleStockManagement;
  final bool moduleSmartOrdering;
  final bool moduleSalesCommission;
  final bool moduleProductTax;
  final bool moduleLocationMap;
  final bool moduleOnlineMode;
  final bool moduleFoodDelivery;
  final String? expirationDate;
  final int? licenseDaysRemaining;
  final bool isLicenseExpired;
  final DateTime? updatedAt;

  const BusinessModuleConfig({
    required this.businessId,
    this.locationId = 0,
    this.companyName = '',
    this.industry = '',
    this.ownerName = '',
    this.email = '',
    this.phone = '',
    this.status = 'Active',
    this.address = '',
    this.addrLine1 = '',
    this.addrLine2 = '',
    this.logoPath = '',
    this.logoUrl = '',
    this.moduleDineIn = false,
    this.moduleQuickSale = true,
    this.moduleAnalyticsDashboard = false,
    this.modulePrinters = false,
    this.moduleBarcode = false,
    this.moduleEmailConfiguration = false,
    this.moduleStockManagement = false,
    this.moduleSmartOrdering = false,
    this.moduleSalesCommission = false,
    this.moduleProductTax = false,
    this.moduleLocationMap = false,
    this.moduleOnlineMode = true,
    this.moduleFoodDelivery = true,
    this.expirationDate,
    this.licenseDaysRemaining,
    this.isLicenseExpired = false,
    this.updatedAt,
  });

  // ── Helper getters ────────────────────────────────
  bool get isDineInEnabled => moduleDineIn;
  bool get isQuickSaleEnabled => true; // Always enabled and locked
  bool get isAnalyticsEnabled => moduleAnalyticsDashboard;
  bool get isPrintersEnabled => modulePrinters;
  bool get isBarcodeEnabled => moduleBarcode;
  bool get isEmailConfigEnabled => moduleEmailConfiguration;
  bool get isStockManagementEnabled => moduleStockManagement;
  bool get isSmartOrderingEnabled => moduleSmartOrdering;
  bool get isSalesCommissionEnabled => moduleSalesCommission;
  bool get isProductTaxEnabled => moduleProductTax;
  bool get isLocationMapEnabled => moduleLocationMap;
  bool get isOnlineModeEnabled => moduleOnlineMode;
  bool get isFoodDeliveryEnabled => moduleFoodDelivery;

  /// Default configuration for a business when no settings are yet cached.
  /// Quick Sale is enabled; all other 6 modules default to disabled.
  factory BusinessModuleConfig.defaultForBusiness(
    String businessId, {
    int locationId = 0,
  }) {
    return BusinessModuleConfig(
      businessId: businessId,
      locationId: locationId,
      moduleQuickSale: true,
      updatedAt: DateTime.now(),
    );
  }

  /// Construct from SQLite database row.
  factory BusinessModuleConfig.fromMap(Map<String, dynamic> map) {
    final rawLoc = map['location_id'];
    final parsedLoc = rawLoc is int
        ? rawLoc
        : (rawLoc is num ? rawLoc.toInt() : int.tryParse('${rawLoc ?? ''}') ?? 0);
    return BusinessModuleConfig(
      businessId: map['business_id']?.toString() ?? '',
      locationId: parsedLoc >= 0 ? parsedLoc : 0,
      companyName: map['company_name']?.toString() ?? '',
      industry: map['industry']?.toString() ?? '',
      ownerName: map['owner_name']?.toString() ?? '',
      email: map['email']?.toString() ?? '',
      phone: map['phone']?.toString() ?? '',
      status: map['status']?.toString() ?? 'Active',
      address: map['address']?.toString() ?? '',
      addrLine1: map['addr_line1']?.toString() ?? '',
      addrLine2: map['addr_line2']?.toString() ?? '',
      logoPath: map['logo_path']?.toString() ?? '',
      logoUrl: map['logo_url']?.toString() ?? '',
      moduleDineIn: (map['module_dine_in'] as int? ?? 0) == 1,
      moduleQuickSale: true,
      moduleAnalyticsDashboard: (map['module_analytics_dashboard'] as int? ?? 0) == 1,
      modulePrinters: (map['module_printers'] as int? ?? 0) == 1,
      moduleBarcode: (map['module_barcode'] as int? ?? 0) == 1,
      moduleEmailConfiguration: (map['module_email_configuration'] as int? ?? 0) == 1,
      moduleStockManagement: (map['module_stock_management'] as int? ?? 0) == 1,
      moduleSmartOrdering: (map['module_smart_ordering'] as int? ?? 0) == 1,
      moduleSalesCommission: (map['module_sales_commission'] as int? ?? 0) == 1,
      moduleProductTax: (map['module_product_tax'] as int? ?? 0) == 1,
      moduleLocationMap: (map['module_location_map'] as int? ?? 0) == 1,
      moduleOnlineMode: (map['module_online_mode'] as int? ?? 1) == 1,
      moduleFoodDelivery: (map['module_food_delivery'] as int? ?? 1) == 1,
      expirationDate: map['expiration_date']?.toString(),
      licenseDaysRemaining: (map['license_days_remaining'] as num?)?.toInt(),
      isLicenseExpired: (map['is_license_expired'] as int? ?? 0) == 1,
      updatedAt: DateTime.tryParse(map['updated_at']?.toString() ?? '') ?? DateTime.now(),
    );
  }

  /// Convert to SQLite map representation.
  Map<String, dynamic> toMap() => {
    'business_id': businessId,
    'location_id': locationId,
    'company_name': companyName,
    'industry': industry,
    'owner_name': ownerName,
    'email': email,
    'phone': phone,
    'status': status,
    'address': address,
    'addr_line1': addrLine1,
    'addr_line2': addrLine2,
    'logo_path': logoPath,
    'logo_url': logoUrl,
    'module_dine_in': moduleDineIn ? 1 : 0,
    'module_quick_sale': 1,
    'module_analytics_dashboard': moduleAnalyticsDashboard ? 1 : 0,
    'module_printers': modulePrinters ? 1 : 0,
    'module_barcode': moduleBarcode ? 1 : 0,
    'module_email_configuration': moduleEmailConfiguration ? 1 : 0,
    'module_stock_management': moduleStockManagement ? 1 : 0,
    'module_smart_ordering': moduleSmartOrdering ? 1 : 0,
    'module_sales_commission': moduleSalesCommission ? 1 : 0,
    'module_product_tax': moduleProductTax ? 1 : 0,
    'module_location_map': moduleLocationMap ? 1 : 0,
    'module_online_mode': moduleOnlineMode ? 1 : 0,
    'module_food_delivery': moduleFoodDelivery ? 1 : 0,
    'expiration_date': expirationDate,
    'license_days_remaining': licenseDaysRemaining,
    'is_license_expired': isLicenseExpired ? 1 : 0,
    'updated_at': (updatedAt ?? DateTime.now()).toIso8601String(),
  };

  /// Parses from backend API responses (`/api/account/modules` or `/api/account`).
  factory BusinessModuleConfig.fromApi({
    required Map<String, dynamic> businessData,
    Map<String, dynamic>? effectiveModules,
  }) {
    final eff = effectiveModules ?? (businessData['effective_modules'] as Map<String, dynamic>?);

    bool toBool(dynamic val, {bool defaultValue = false}) {
      if (val == null) return defaultValue;
      if (val is bool) return val;
      if (val is num) return val != 0;
      final s = val.toString().toLowerCase();
      return s == '1' || s == 'true';
    }

    final bizId = businessData['business_id']?.toString() ?? '';
    final rawLoc = businessData['location_id'] ?? eff?['location_id'];
    final parsedLoc = rawLoc is int
        ? rawLoc
        : (rawLoc is num ? rawLoc.toInt() : int.tryParse('${rawLoc ?? ''}') ?? 0);
    final expDate = (businessData['expiration_date'] ?? businessData['business_expiration_date'])?.toString();
    final daysRem = (businessData['license_days_remaining'] ?? businessData['days_remaining']) as num?;
    final expired = businessData['is_license_expired'] == true;

    return BusinessModuleConfig(
      businessId: bizId,
      locationId: parsedLoc >= 0 ? parsedLoc : 0,
      companyName: businessData['company_name']?.toString() ?? '',
      industry: businessData['industry']?.toString() ?? '',
      ownerName: businessData['username']?.toString() ?? businessData['owner_name']?.toString() ?? '',
      email: businessData['email']?.toString() ?? '',
      phone: businessData['phone']?.toString() ?? '',
      status: businessData['status']?.toString() ?? 'Active',
      address: businessData['address']?.toString() ?? '',
      addrLine1: businessData['addr_line1']?.toString() ?? '',
      addrLine2: businessData['addr_line2']?.toString() ?? '',
      logoPath: businessData['logo_path']?.toString() ?? '',
      logoUrl: businessData['logo_url']?.toString() ?? businessData['store_logo_path']?.toString() ?? '',
      moduleDineIn: toBool(eff?['module_dine_in'] ?? businessData['module_dine_in']),
      moduleQuickSale: true,
      moduleAnalyticsDashboard: toBool(eff?['module_analytics_dashboard'] ?? businessData['module_analytics_dashboard']),
      modulePrinters: toBool(eff?['module_printers'] ?? businessData['module_printers']),
      moduleBarcode: toBool(eff?['module_barcode'] ?? businessData['module_barcode']),
      moduleEmailConfiguration: toBool(eff?['module_email_configuration'] ?? businessData['module_email_configuration']),
      moduleStockManagement: toBool(eff?['module_stock_management'] ?? businessData['module_stock_management']),
      moduleSmartOrdering: toBool(eff?['module_smart_ordering'] ?? businessData['module_smart_ordering']),
      moduleSalesCommission: toBool(eff?['module_sales_commission'] ?? businessData['module_sales_commission']),
      moduleProductTax: toBool(eff?['module_product_tax'] ?? businessData['module_product_tax']),
      moduleLocationMap: toBool(eff?['module_location_map'] ?? businessData['module_location_map']),
      moduleOnlineMode: toBool(
        eff?['module_online_mode'] ?? businessData['module_online_mode'],
        defaultValue: true,
      ),
      moduleFoodDelivery: toBool(
        eff?['module_food_delivery'] ?? businessData['module_food_delivery'],
        defaultValue: true,
      ),
      expirationDate: expDate,
      licenseDaysRemaining: daysRem?.toInt(),
      isLicenseExpired: expired,
      updatedAt: DateTime.now(),
    );
  }

  BusinessModuleConfig copyWith({
    String? businessId,
    int? locationId,
    String? companyName,
    String? industry,
    String? ownerName,
    String? email,
    String? phone,
    String? status,
    String? address,
    String? addrLine1,
    String? addrLine2,
    String? logoPath,
    String? logoUrl,
    bool? moduleDineIn,
    bool? moduleQuickSale,
    bool? moduleAnalyticsDashboard,
    bool? modulePrinters,
    bool? moduleBarcode,
    bool? moduleEmailConfiguration,
    bool? moduleStockManagement,
    bool? moduleSmartOrdering,
    bool? moduleSalesCommission,
    bool? moduleProductTax,
    bool? moduleLocationMap,
    bool? moduleOnlineMode,
    bool? moduleFoodDelivery,
    String? expirationDate,
    int? licenseDaysRemaining,
    bool? isLicenseExpired,
    DateTime? updatedAt,
  }) {
    return BusinessModuleConfig(
      businessId: businessId ?? this.businessId,
      locationId: locationId ?? this.locationId,
      companyName: companyName ?? this.companyName,
      industry: industry ?? this.industry,
      ownerName: ownerName ?? this.ownerName,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      status: status ?? this.status,
      address: address ?? this.address,
      addrLine1: addrLine1 ?? this.addrLine1,
      addrLine2: addrLine2 ?? this.addrLine2,
      logoPath: logoPath ?? this.logoPath,
      logoUrl: logoUrl ?? this.logoUrl,
      moduleDineIn: moduleDineIn ?? this.moduleDineIn,
      moduleQuickSale: true, // Always true
      moduleAnalyticsDashboard: moduleAnalyticsDashboard ?? this.moduleAnalyticsDashboard,
      modulePrinters: modulePrinters ?? this.modulePrinters,
      moduleBarcode: moduleBarcode ?? this.moduleBarcode,
      moduleEmailConfiguration: moduleEmailConfiguration ?? this.moduleEmailConfiguration,
      moduleStockManagement: moduleStockManagement ?? this.moduleStockManagement,
      moduleSmartOrdering: moduleSmartOrdering ?? this.moduleSmartOrdering,
      moduleSalesCommission: moduleSalesCommission ?? this.moduleSalesCommission,
      moduleProductTax: moduleProductTax ?? this.moduleProductTax,
      moduleLocationMap: moduleLocationMap ?? this.moduleLocationMap,
      moduleOnlineMode: moduleOnlineMode ?? this.moduleOnlineMode,
      moduleFoodDelivery: moduleFoodDelivery ?? this.moduleFoodDelivery,
      expirationDate: expirationDate ?? this.expirationDate,
      licenseDaysRemaining: licenseDaysRemaining ?? this.licenseDaysRemaining,
      isLicenseExpired: isLicenseExpired ?? this.isLicenseExpired,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  String toJsonString() => jsonEncode(toMap());

  factory BusinessModuleConfig.fromJsonString(String source) =>
      BusinessModuleConfig.fromMap(jsonDecode(source) as Map<String, dynamic>);

  @override
  String toString() {
    return 'BusinessModuleConfig(biz: $businessId, dineIn: $moduleDineIn, quickSale: $moduleQuickSale, analytics: $moduleAnalyticsDashboard, printers: $modulePrinters, barcode: $moduleBarcode, email: $moduleEmailConfiguration, stock: $moduleStockManagement, smartOrdering: $moduleSmartOrdering, salesCommission: $moduleSalesCommission)';
  }
}
