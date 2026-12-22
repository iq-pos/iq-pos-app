import 'dart:convert';

/// Represents an operational branch/location belonging to a business.
class LocationModel {
  final int id;
  final String businessId;
  final String locationCode;
  final String name;
  final String? email;
  final String? phone;
  final String? address;
  final String? addrLine1;
  final String? addrLine2;
  final String? city;
  final String? state;
  final String? postalCode;
  final String? country;
  final double? latitude;
  final double? longitude;
  final String? placeId;
  final String? formattedAddress;
  final String timezone;
  final bool isDefault;
  final String status;
  final int terminalsCount;
  final int tablesCount;
  final int staffCount;
  final String? expirationDate;
  final String? renewalDate;
  final String renewalStatus;

  const LocationModel({
    required this.id,
    required this.businessId,
    this.locationCode = '',
    required this.name,
    this.email,
    this.phone,
    this.address,
    this.addrLine1,
    this.addrLine2,
    this.city,
    this.state,
    this.postalCode,
    this.country,
    this.latitude,
    this.longitude,
    this.placeId,
    this.formattedAddress,
    this.timezone = 'UTC',
    this.isDefault = false,
    this.status = 'Active',
    this.terminalsCount = 0,
    this.tablesCount = 0,
    this.staffCount = 0,
    this.expirationDate,
    this.renewalDate,
    this.renewalStatus = 'None',
  });

  bool get isActive => status.toLowerCase() == 'active';

  bool get hasCoordinates =>
      latitude != null &&
      longitude != null &&
      latitude!.isFinite &&
      longitude!.isFinite &&
      latitude! >= -90 &&
      latitude! <= 90 &&
      longitude! >= -180 &&
      longitude! <= 180;

  static double? _parseDoubleOrNull(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    final s = '$v'.trim();
    if (s.isEmpty) return null;
    return double.tryParse(s);
  }

  String get displayLabel {
    final cleanCode = locationCode.trim();
    if (cleanCode.isEmpty) return name;
    return '$name ($cleanCode)';
  }

  static int _parseInt(dynamic v, [int fallback = 0]) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('${v ?? ''}') ?? fallback;
  }

  static bool _parseBool(dynamic v) {
    if (v is bool) return v;
    if (v is num) return v != 0;
    final s = '${v ?? ''}'.trim().toLowerCase();
    return s == 'true' || s == '1';
  }

  factory LocationModel.fromJson(Map<String, dynamic> json) {
    return LocationModel(
      id: _parseInt(json['id']),
      businessId: json['business_id']?.toString() ?? '',
      locationCode: json['location_code']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Location',
      email: json['email']?.toString(),
      phone: json['phone']?.toString(),
      address: json['address']?.toString(),
      addrLine1: json['addr_line1']?.toString(),
      addrLine2: json['addr_line2']?.toString(),
      city: json['city']?.toString(),
      state: json['state']?.toString(),
      postalCode: json['postal_code']?.toString(),
      country: json['country']?.toString(),
      latitude: _parseDoubleOrNull(json['latitude']),
      longitude: _parseDoubleOrNull(json['longitude']),
      placeId: json['place_id']?.toString(),
      formattedAddress: json['formatted_address']?.toString(),
      timezone: json['timezone']?.toString() ?? 'UTC',
      isDefault: _parseBool(json['is_default']),
      status: json['status']?.toString() ?? 'Active',
      terminalsCount: _parseInt(json['terminals_count']),
      tablesCount: _parseInt(json['tables_count']),
      staffCount: _parseInt(json['staff_count']),
      expirationDate: json['expiration_date']?.toString(),
      renewalDate: json['renewal_date']?.toString(),
      renewalStatus: json['renewal_status']?.toString() ?? 'None',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'business_id': businessId,
        'location_code': locationCode,
        'name': name,
        'email': email,
        'phone': phone,
        'address': address,
        'addr_line1': addrLine1,
        'addr_line2': addrLine2,
        'city': city,
        'state': state,
        'postal_code': postalCode,
        'country': country,
        'latitude': latitude,
        'longitude': longitude,
        'place_id': placeId,
        'formatted_address': formattedAddress,
        'timezone': timezone,
        'is_default': isDefault,
        'status': status,
        'terminals_count': terminalsCount,
        'tables_count': tablesCount,
        'staff_count': staffCount,
        'expiration_date': expirationDate,
        'renewal_date': renewalDate,
        'renewal_status': renewalStatus,
      };

  String toJsonString() => jsonEncode(toJson());

  static LocationModel fromJsonString(String source) =>
      LocationModel.fromJson(jsonDecode(source) as Map<String, dynamic>);

  LocationModel copyWith({
    int? id,
    String? businessId,
    String? locationCode,
    String? name,
    String? email,
    String? phone,
    String? address,
    String? addrLine1,
    String? addrLine2,
    String? city,
    String? state,
    String? postalCode,
    String? country,
    double? latitude,
    double? longitude,
    String? placeId,
    String? formattedAddress,
    String? timezone,
    bool? isDefault,
    String? status,
    int? terminalsCount,
    int? tablesCount,
    int? staffCount,
    String? expirationDate,
    String? renewalDate,
    String? renewalStatus,
  }) {
    return LocationModel(
      id: id ?? this.id,
      businessId: businessId ?? this.businessId,
      locationCode: locationCode ?? this.locationCode,
      name: name ?? this.name,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      address: address ?? this.address,
      addrLine1: addrLine1 ?? this.addrLine1,
      addrLine2: addrLine2 ?? this.addrLine2,
      city: city ?? this.city,
      state: state ?? this.state,
      postalCode: postalCode ?? this.postalCode,
      country: country ?? this.country,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      placeId: placeId ?? this.placeId,
      formattedAddress: formattedAddress ?? this.formattedAddress,
      timezone: timezone ?? this.timezone,
      isDefault: isDefault ?? this.isDefault,
      status: status ?? this.status,
      terminalsCount: terminalsCount ?? this.terminalsCount,
      tablesCount: tablesCount ?? this.tablesCount,
      staffCount: staffCount ?? this.staffCount,
      expirationDate: expirationDate ?? this.expirationDate,
      renewalDate: renewalDate ?? this.renewalDate,
      renewalStatus: renewalStatus ?? this.renewalStatus,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LocationModel && runtimeType == other.runtimeType && id == other.id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'LocationModel($id, $name, code: $locationCode, status: $status)';
}
