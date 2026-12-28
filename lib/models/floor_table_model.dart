class FloorModel {
  final int id;
  final String name;
  final int tableCount;
  final int canvasWidth;
  final int canvasHeight;
  final String? createdAt;

  FloorModel({
    required this.id,
    required this.name,
    this.tableCount = 0,
    this.canvasWidth = 1200,
    this.canvasHeight = 800,
    this.createdAt,
  });

  factory FloorModel.fromJson(Map<String, dynamic> json) {
    return FloorModel(
      id: json['id'] is int ? json['id'] : int.parse(json['id'].toString()),
      name: json['name'] as String? ?? '',
      tableCount: json['table_count'] is int
          ? json['table_count']
          : int.tryParse(json['table_count']?.toString() ?? '0') ?? 0,
      canvasWidth: (json['canvas_width'] as num?)?.toInt() ?? 1200,
      canvasHeight: (json['canvas_height'] as num?)?.toInt() ?? 800,
      createdAt: json['created_at'] as String?,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'table_count': tableCount,
      'canvas_width': canvasWidth,
      'canvas_height': canvasHeight,
      'created_at': createdAt,
    };
  }
}

class TableModel {
  final int id;
  final int floorId;
  final String? floorName;
  final String tableName;
  final String status; // 'Available' | 'Reserved'
  final int pax;
  final String shape; // 'Square' | 'Rectangle' | 'Circle'
  final double positionX;
  final double positionY;
  final double width;
  final double height;
  final bool hasActiveOrder;
  final int? activeOrderId;
  final String? activeOrderNumber;
  final String? qrUrl;
  final String? qrDataUrl;
  final String? createdAt;
  final String? businessId;

  TableModel({
    required this.id,
    required this.floorId,
    this.floorName,
    required this.tableName,
    this.status = 'Available',
    this.pax = 0,
    this.shape = 'Square',
    this.positionX = 0.0,
    this.positionY = 0.0,
    this.width = 100.0,
    this.height = 100.0,
    this.hasActiveOrder = false,
    this.activeOrderId,
    this.activeOrderNumber,
    this.qrUrl,
    this.qrDataUrl,
    this.createdAt,
    this.businessId,
  });

  factory TableModel.fromJson(Map<String, dynamic> json) {
    final rawHasActive = json['has_active_order'];
    final bool hasActive = rawHasActive == true ||
        rawHasActive == 1 ||
        rawHasActive == '1' ||
        rawHasActive == 'true';

    final String rawShape = json['shape'] as String? ?? 'Square';
    final double defaultW = rawShape == 'Rectangle' ? 140.0 : 100.0;
    final double defaultH = rawShape == 'Rectangle' ? 90.0 : 100.0;

    final rawPax = json['pax'];
    final int paxVal = rawPax is int
        ? rawPax
        : rawPax is num
            ? rawPax.toInt()
            : int.tryParse(rawPax?.toString() ?? '') ?? 0;

    return TableModel(
      id: json['id'] is int ? json['id'] : int.parse(json['id'].toString()),
      floorId: json['floor_id'] is int
          ? json['floor_id']
          : int.parse(json['floor_id'].toString()),
      floorName: json['floor_name'] as String?,
      tableName: json['table_name'] as String? ?? '',
      status: json['status'] as String? ?? 'Available',
      pax: paxVal,
      shape: rawShape,
      positionX: (json['position_x'] as num?)?.toDouble() ?? 0.0,
      positionY: (json['position_y'] as num?)?.toDouble() ?? 0.0,
      width: (json['width'] as num?)?.toDouble() ?? defaultW,
      height: (json['height'] as num?)?.toDouble() ?? defaultH,
      hasActiveOrder: hasActive,
      activeOrderId: json['active_order_id'] is int
          ? json['active_order_id']
          : int.tryParse(json['active_order_id']?.toString() ?? ''),
      activeOrderNumber: json['active_order_number'] as String?,
      qrUrl: json['qr_url'] as String?,
      qrDataUrl: json['qr_data_url'] as String?,
      createdAt: json['created_at'] as String?,
      businessId: json['business_id']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'floor_id': floorId,
      'floor_name': floorName,
      'table_name': tableName,
      'status': status,
      'pax': pax,
      'shape': shape,
      'position_x': positionX,
      'position_y': positionY,
      'width': width,
      'height': height,
      'has_active_order': hasActiveOrder,
      'active_order_id': activeOrderId,
      'active_order_number': activeOrderNumber,
      'qr_url': qrUrl,
      'qr_data_url': qrDataUrl,
      'created_at': createdAt,
      'business_id': businessId,
    };
  }

  TableModel copyWith({
    int? id,
    int? floorId,
    String? floorName,
    String? tableName,
    String? status,
    int? pax,
    String? shape,
    double? positionX,
    double? positionY,
    double? width,
    double? height,
    bool? hasActiveOrder,
    int? activeOrderId,
    String? activeOrderNumber,
    bool clearActiveOrder = false,
    String? qrUrl,
    String? qrDataUrl,
    String? createdAt,
    String? businessId,
  }) {
    return TableModel(
      id: id ?? this.id,
      floorId: floorId ?? this.floorId,
      floorName: floorName ?? this.floorName,
      tableName: tableName ?? this.tableName,
      status: status ?? this.status,
      pax: pax ?? this.pax,
      shape: shape ?? this.shape,
      positionX: positionX ?? this.positionX,
      positionY: positionY ?? this.positionY,
      width: width ?? this.width,
      height: height ?? this.height,
      hasActiveOrder: hasActiveOrder ?? this.hasActiveOrder,
      activeOrderId: clearActiveOrder ? null : (activeOrderId ?? this.activeOrderId),
      activeOrderNumber:
          clearActiveOrder ? null : (activeOrderNumber ?? this.activeOrderNumber),
      qrUrl: qrUrl ?? this.qrUrl,
      qrDataUrl: qrDataUrl ?? this.qrDataUrl,
      createdAt: createdAt ?? this.createdAt,
      businessId: businessId ?? this.businessId,
    );
  }

  bool get isAvailable => status == 'Available' && !hasActiveOrder;
  bool get isReserved => status == 'Reserved' && !hasActiveOrder;
  bool get isPaymentCompleted => status == 'Completed' && !hasActiveOrder;
  bool get isInKitchen => hasActiveOrder;
}
