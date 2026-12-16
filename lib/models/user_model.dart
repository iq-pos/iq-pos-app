import 'dart:convert';
import '../utils/geo_helper.dart';
import 'location_model.dart';

/// Represents an authenticated user returned from the backend.
///
/// Two kinds of account arrive through this model. The business owner is
/// created at registration and has the full company profile. Staff accounts are
/// created from the Terminal Management portal and carry only a username,
/// email and password — their `company_name`, `phone` and `industry` are null,
/// so those fields are optional here and read back as empty strings.
class UserModel {
  final int id;
  final String businessId;
  final int? locationId;
  final String? locationName;
  final double? locationLatitude;
  final double? locationLongitude;
  final List<LocationModel> allowedLocations;

  /// The licensing identity, minted once at registration and never changed.
  /// Shared with the IQ Admin console, which approves and renews against it.
  /// Empty for accounts created before licensing existed.
  final String customerId;

  final String companyName;
  final String ownerName;
  final String username;
  final String email;
  final String phone;
  final String industry;
  final String role;
  final String status;
  final String? createdAt;
  final String? address;
  final String? addrLine1;
  final String? addrLine2;
  final String? logoPath;

  /// `YYYY-MM-DD` the business's license runs out, or null when it carries no
  /// expiry. The date belongs to the business, not to this user — every account
  /// of the business reads back the same one.
  final String? expirationDate;

  /// Whole days until [expirationDate]; negative once past, null when there is
  /// no expiry. Used to warn before the license actually lapses.
  final int? licenseDaysRemaining;
  final double? salesCommissionPercentage;

  const UserModel({
    required this.id,
    required this.businessId,
    this.locationId,
    this.locationName,
    this.locationLatitude,
    this.locationLongitude,
    this.allowedLocations = const [],
    this.customerId = '',
    this.companyName = '',
    this.ownerName = '',
    required this.username,
    required this.email,
    this.phone = '',
    this.industry = '',
    required this.role,
    this.status = 'Active',
    this.createdAt,
    this.address,
    this.addrLine1,
    this.addrLine2,
    this.logoPath,
    this.expirationDate,
    this.licenseDaysRemaining,
    this.salesCommissionPercentage,
  });

  /// True for the business owner, who may reach the admin-only screens — and
  /// who is the only account allowed to request a license renewal.
  bool get isAdmin => role == 'Admin';

  factory UserModel.fromJson(Map<String, dynamic> json) {
    final rawLocId = json['location_id'];
    final parsedLocId = rawLocId is int
        ? rawLocId
        : (rawLocId is num ? rawLocId.toInt() : int.tryParse('${rawLocId ?? ''}'));
    final rawAllowed = json['allowed_locations'];
    final allowedLocs = <LocationModel>[];
    if (rawAllowed is List) {
      for (final item in rawAllowed) {
        if (item is Map<String, dynamic>) {
          allowedLocs.add(LocationModel.fromJson(item));
        } else if (item is Map) {
          allowedLocs.add(LocationModel.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }

    final parsedLocLat = GeoHelper.parseNullableCoord(json['location_latitude']);
    final parsedLocLng = GeoHelper.parseNullableCoord(json['location_longitude']);
    final validLocCoords = GeoHelper.isValidLatLng(parsedLocLat, parsedLocLng);

    return UserModel(
      id: json['id'] as int,
      businessId: json['business_id']?.toString() ?? '',
      locationId: (parsedLocId != null && parsedLocId > 0) ? parsedLocId : null,
      locationName: json['location_name']?.toString(),
      locationLatitude: validLocCoords ? parsedLocLat : null,
      locationLongitude: validLocCoords ? parsedLocLng : null,
      allowedLocations: allowedLocs,
      customerId: json['customer_id']?.toString() ?? '',
      companyName: json['company_name']?.toString() ?? '',
      ownerName: json['owner_name']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      industry: json['industry']?.toString() ?? '',
      role: json['role']?.toString() ?? 'Staff',
      status: json['status']?.toString() ?? 'Active',
      createdAt: json['created_at']?.toString(),
      address: json['address']?.toString(),
      addrLine1: json['addr_line1']?.toString() ?? json['address_line1']?.toString(),
      addrLine2: json['addr_line2']?.toString() ?? json['address_line2']?.toString(),
      logoPath: json['logo_path']?.toString() ?? json['store_logo']?.toString(),
      expirationDate: json['expiration_date']?.toString(),
      licenseDaysRemaining: json['license_days_remaining'] is num
          ? (json['license_days_remaining'] as num).toInt()
          : null,
      salesCommissionPercentage: json['sales_commission_percentage'] is num
          ? (json['sales_commission_percentage'] as num).toDouble()
          : (json['sales_commission_percentage'] != null
              ? double.tryParse(json['sales_commission_percentage'].toString())
              : null),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'business_id': businessId,
        if (locationId != null) 'location_id': locationId,
        if (locationName != null) 'location_name': locationName,
        if (locationLatitude != null) 'location_latitude': locationLatitude,
        if (locationLongitude != null) 'location_longitude': locationLongitude,
        if (allowedLocations.isNotEmpty)
          'allowed_locations': allowedLocations.map((l) => l.toJson()).toList(),
        'customer_id': customerId,
        'company_name': companyName,
        'owner_name': ownerName,
        'username': username,
        'email': email,
        'phone': phone,
        'industry': industry,
        'role': role,
        'status': status,
        'created_at': createdAt,
        'address': address,
        'addr_line1': addrLine1,
        'addr_line2': addrLine2,
        'logo_path': logoPath,
        'expiration_date': expirationDate,
        'license_days_remaining': licenseDaysRemaining,
        'sales_commission_percentage': salesCommissionPercentage,
      };

  /// Serialize to a JSON string (for SharedPreferences storage).
  String toJsonString() => jsonEncode(toJson());

  /// Deserialize from a JSON string (from SharedPreferences).
  static UserModel fromJsonString(String jsonString) {
    return UserModel.fromJson(jsonDecode(jsonString) as Map<String, dynamic>);
  }

  @override
  String toString() =>
      'UserModel(id: $id, businessId: $businessId, username: $username, role: $role)';
}
