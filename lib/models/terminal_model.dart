import 'dart:convert';

/// A till/station registered in the Terminal Management portal.
///
/// A business has exactly one Primary terminal and any number of Sub terminals.
/// The distinction is not cosmetic: Primary owns receipt and kitchen printing
/// and receives the live order feed, while Sub terminals only create and update
/// orders. [isPrimary] is what the POS gates those features on.
///
/// [printReceipt] is set by the Primary Terminal operator in the Terminals
/// settings screen. When true, any completed order from this terminal triggers
/// the Primary POS to auto-print the customer receipt via its local printers.
class TerminalModel {
  final int id;
  final String businessId;
  final int? locationId;
  final String? locationName;
  final String? locationCode;
  final String terminalName;
  final String terminalCode;
  final String terminalType;
  final String status;
  final bool printReceipt;
  final String? deviceId;
  final String? deviceName;
  final String pairingStatus;
  final String approvalStatus;
  final String? pairedAt;
  final String? approvedAt;
  final int? approvedBy;
  final String? approvedByName;
  final String? createdAt;

  const TerminalModel({
    required this.id,
    required this.businessId,
    this.locationId,
    this.locationName,
    this.locationCode,
    required this.terminalName,
    required this.terminalCode,
    required this.terminalType,
    required this.status,
    this.printReceipt = true,
    this.deviceId,
    this.deviceName,
    this.pairingStatus = pairingUnpaired,
    this.approvalStatus = approvalApproved,
    this.pairedAt,
    this.approvedAt,
    this.approvedBy,
    this.approvedByName,
    this.createdAt,
  });

  static const String typePrimary = 'Primary';
  static const String typeSub = 'Sub';
  static const String pairingPaired = 'Paired';
  static const String pairingUnpaired = 'Unpaired';
  static const String approvalApproved = 'Approved';
  static const String approvalPending = 'Pending';
  static const String approvalRejected = 'Rejected';

  bool get isPrimary => terminalType == typePrimary;
  bool get isSub => !isPrimary;
  bool get isActive => status == 'Active';
  bool get isPaired =>
      pairingStatus == pairingPaired && (deviceId?.trim().isNotEmpty ?? false);
  bool get isApproved => approvalStatus == approvalApproved;
  bool get isPendingApproval => approvalStatus == approvalPending;
  bool get isRejectedApproval => approvalStatus == approvalRejected;

  /// Whether this terminal may print receipts and kitchen tickets.
  /// Only the Primary terminal owns printing.
  bool get canPrint => isPrimary && isActive;

  factory TerminalModel.fromJson(Map<String, dynamic> json) {
    // Backend returns TINYINT(1) as integer 0/1. Accept both bool and int.
    bool parsePrintReceipt(dynamic v) {
      if (v == null) return true;
      if (v is bool) return v;
      return v != 0;
    }

    final rawLocId = json['location_id'];
    final parsedLocId = rawLocId is int
        ? rawLocId
        : (rawLocId is num ? rawLocId.toInt() : int.tryParse('${rawLocId ?? ''}'));

    final rawApprovedBy = json['approved_by'];
    final parsedApprovedBy = rawApprovedBy is int
        ? rawApprovedBy
        : (rawApprovedBy is num
            ? rawApprovedBy.toInt()
            : int.tryParse('${rawApprovedBy ?? ''}'));

    final rawPairing = json['pairing_status']?.toString().trim();
    final rawApproval = json['approval_status']?.toString().trim();

    return TerminalModel(
      id: json['id'] is int
          ? json['id'] as int
          : int.tryParse('${json['id']}') ?? 0,
      businessId: json['business_id']?.toString() ?? '',
      locationId: (parsedLocId != null && parsedLocId > 0) ? parsedLocId : null,
      locationName: json['location_name']?.toString(),
      locationCode: json['location_code']?.toString(),
      terminalName: json['terminal_name']?.toString() ?? '',
      terminalCode: json['terminal_code']?.toString() ?? '',
      terminalType: json['terminal_type']?.toString() ?? typeSub,
      status: json['status']?.toString() ?? 'Active',
      printReceipt: parsePrintReceipt(json['print_receipt']),
      deviceId: json['device_id']?.toString(),
      deviceName: json['device_name']?.toString(),
      pairingStatus: (rawPairing == pairingPaired || rawPairing == pairingUnpaired)
          ? rawPairing!
          : pairingUnpaired,
      approvalStatus: (rawApproval == approvalApproved ||
              rawApproval == approvalPending ||
              rawApproval == approvalRejected)
          ? rawApproval!
          : approvalApproved,
      pairedAt: json['paired_at']?.toString(),
      approvedAt: json['approved_at']?.toString(),
      approvedBy: parsedApprovedBy,
      approvedByName: json['approved_by_name']?.toString(),
      createdAt: json['created_at']?.toString(),
    );
  }

  TerminalModel copyWith({
    int? id,
    String? businessId,
    int? locationId,
    String? locationName,
    String? locationCode,
    String? terminalName,
    String? terminalCode,
    String? terminalType,
    String? status,
    bool? printReceipt,
    String? deviceId,
    String? deviceName,
    String? pairingStatus,
    String? approvalStatus,
    String? pairedAt,
    String? approvedAt,
    int? approvedBy,
    String? approvedByName,
    String? createdAt,
  }) {
    return TerminalModel(
      id: id ?? this.id,
      businessId: businessId ?? this.businessId,
      locationId: locationId ?? this.locationId,
      locationName: locationName ?? this.locationName,
      locationCode: locationCode ?? this.locationCode,
      terminalName: terminalName ?? this.terminalName,
      terminalCode: terminalCode ?? this.terminalCode,
      terminalType: terminalType ?? this.terminalType,
      status: status ?? this.status,
      printReceipt: printReceipt ?? this.printReceipt,
      deviceId: deviceId ?? this.deviceId,
      deviceName: deviceName ?? this.deviceName,
      pairingStatus: pairingStatus ?? this.pairingStatus,
      approvalStatus: approvalStatus ?? this.approvalStatus,
      pairedAt: pairedAt ?? this.pairedAt,
      approvedAt: approvedAt ?? this.approvedAt,
      approvedBy: approvedBy ?? this.approvedBy,
      approvedByName: approvedByName ?? this.approvedByName,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'business_id': businessId,
        if (locationId != null) 'location_id': locationId,
        if (locationName != null) 'location_name': locationName,
        if (locationCode != null) 'location_code': locationCode,
        'terminal_name': terminalName,
        'terminal_code': terminalCode,
        'terminal_type': terminalType,
        'status': status,
        'print_receipt': printReceipt,
        if (deviceId != null) 'device_id': deviceId,
        if (deviceName != null) 'device_name': deviceName,
        'pairing_status': pairingStatus,
        'approval_status': approvalStatus,
        if (pairedAt != null) 'paired_at': pairedAt,
        if (approvedAt != null) 'approved_at': approvedAt,
        if (approvedBy != null) 'approved_by': approvedBy,
        if (approvedByName != null) 'approved_by_name': approvedByName,
        'created_at': createdAt,
      };

  String toJsonString() => jsonEncode(toJson());

  static TerminalModel fromJsonString(String source) =>
      TerminalModel.fromJson(jsonDecode(source) as Map<String, dynamic>);

  @override
  String toString() =>
      'TerminalModel($id, $terminalName, loc: $locationId, $terminalType, $status, printReceipt: $printReceipt)';
}
