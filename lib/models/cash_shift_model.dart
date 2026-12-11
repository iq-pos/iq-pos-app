import 'dart:convert';

/// Per-payment-method collected sales total for a cash register shift.
class ShiftPaymentMethodTotal {
  final String paymentMethod;
  final int orderCount;
  final double totalAmount;

  const ShiftPaymentMethodTotal({
    required this.paymentMethod,
    this.orderCount = 0,
    required this.totalAmount,
  });

  factory ShiftPaymentMethodTotal.fromJson(Map<String, dynamic> json) {
    final rawCount = json['order_count'];
    final rawTotal = json['total_amount'];
    return ShiftPaymentMethodTotal(
      paymentMethod: json['payment_method']?.toString() ?? 'Cash',
      orderCount: rawCount is int ? rawCount : int.tryParse('${rawCount ?? 0}') ?? 0,
      totalAmount: rawTotal is num ? rawTotal.toDouble() : double.tryParse('${rawTotal ?? 0}') ?? 0.0,
    );
  }

  Map<String, dynamic> toJson() => {
    'payment_method': paymentMethod,
    'order_count': orderCount,
    'total_amount': totalAmount,
  };
}

/// Per-payment-method refund breakdown item for a cash register shift / report.
class ShiftRefundBreakdownItem {
  final String paymentMethod;
  final int refundedOrderCount;
  final int refundCount;
  final double totalAmount;

  const ShiftRefundBreakdownItem({
    required this.paymentMethod,
    this.refundedOrderCount = 0,
    this.refundCount = 0,
    required this.totalAmount,
  });

  factory ShiftRefundBreakdownItem.fromJson(Map<String, dynamic> json) {
    final rawOrderCount = json['refunded_order_count'] ?? json['order_count'];
    final rawCount = json['refund_count'];
    final rawTotal = json['total_amount'] ?? json['refund_amount'];
    return ShiftRefundBreakdownItem(
      paymentMethod: json['payment_method']?.toString() ?? 'Cash',
      refundedOrderCount: rawOrderCount is int ? rawOrderCount : int.tryParse('${rawOrderCount ?? 0}') ?? 0,
      refundCount: rawCount is int ? rawCount : int.tryParse('${rawCount ?? 0}') ?? 0,
      totalAmount: rawTotal is num ? rawTotal.toDouble() : double.tryParse('${rawTotal ?? 0}') ?? 0.0,
    );
  }

  Map<String, dynamic> toJson() => {
    'payment_method': paymentMethod,
    'refunded_order_count': refundedOrderCount,
    'refund_count': refundCount,
    'total_amount': totalAmount,
  };
}

/// Represents a cash register shift session for a physical cash drawer.
class CashShiftModel {
  final int id;
  final String shiftNumber;
  final String businessId;
  final int terminalId;
  final String terminalName;
  final String terminalType;
  final int openedByUserId;
  final String openedByUsername;
  final int? closedByUserId;
  final String? closedByUsername;
  final String status; // 'Open' or 'Closed'
  final DateTime openedAt;
  final DateTime? closedAt;

  // Running cash & financial metrics
  final double openingFloat;
  final double totalCashIn;
  final double totalCashOut;
  final double totalCashSales;
  final double totalCashRefunds;
  final double totalCardSales;
  final double totalUpiSales;
  final double totalCreditsSales;
  final double totalPointsSales;
  final double totalOtherSales;
  final double expectedCash;
  final double? actualCash;
  final double? discrepancy;

  final Map<String, dynamic>? denominations;
  final String? openingNotes;
  final String? closingNotes;

  // Live enriched counters (if available from getCurrentShift)
  final int liveCashOrderCount;
  final int liveCashRefundCount;
  final int liveCreditsOrderCount;
  final int livePointsOrderCount;
  final int totalRefundedOrders;
  final List<ShiftPaymentMethodTotal> paymentBreakdown;
  final List<ShiftRefundBreakdownItem> refundBreakdown;

  // Round-Off and Revenue Metrics
  final double roundOff;
  final double roundUp;
  final double roundDown;
  final double totalShiftRevenue;
  final double totalCollection;
  final Map<String, dynamic>? zReportRevenue;

  const CashShiftModel({
    required this.id,
    required this.shiftNumber,
    required this.businessId,
    required this.terminalId,
    required this.terminalName,
    required this.terminalType,
    required this.openedByUserId,
    required this.openedByUsername,
    this.closedByUserId,
    this.closedByUsername,
    required this.status,
    required this.openedAt,
    this.closedAt,
    required this.openingFloat,
    this.totalCashIn = 0.0,
    this.totalCashOut = 0.0,
    this.totalCashSales = 0.0,
    this.totalCashRefunds = 0.0,
    this.totalCardSales = 0.0,
    this.totalUpiSales = 0.0,
    this.totalCreditsSales = 0.0,
    this.totalPointsSales = 0.0,
    this.totalOtherSales = 0.0,
    required this.expectedCash,
    this.actualCash,
    this.discrepancy,
    this.denominations,
    this.openingNotes,
    this.closingNotes,
    this.liveCashOrderCount = 0,
    this.liveCashRefundCount = 0,
    this.liveCreditsOrderCount = 0,
    this.livePointsOrderCount = 0,
    this.totalRefundedOrders = 0,
    this.paymentBreakdown = const [],
    this.refundBreakdown = const [],
    this.roundOff = 0.0,
    this.roundUp = 0.0,
    this.roundDown = 0.0,
    this.totalShiftRevenue = 0.0,
    this.totalCollection = 0.0,
    this.zReportRevenue,
  });

  bool get isOpen =>
      status.toLowerCase() == 'open' || status.toLowerCase() == 'active';
  bool get isClosed => status.toLowerCase() == 'closed';

  bool get isBalanced => discrepancy != null && discrepancy!.abs() <= 0.005;
  bool get isOver => discrepancy != null && discrepancy! > 0.005;
  bool get isShort => discrepancy != null && discrepancy! < -0.005;

  /// Net Sales after discounts and coupons, excluding GST.
  double get zReportNetSales {
    double parseNum(dynamic v) =>
        v is num ? v.toDouble() : (double.tryParse('${v ?? 0}') ?? 0.0);

    final z = zReportRevenue;
    if (z != null &&
        (z.containsKey('gross_sales') ||
            z.containsKey('discount') ||
            z.containsKey('coupons'))) {
      final gross = parseNum(z['gross_sales']);
      final disc = parseNum(z['discount']);
      final cb = z['coupon_breakdown'];
      final coup = z.containsKey('coupons')
          ? parseNum(z['coupons'])
          : (cb is Map ? parseNum(cb['total_coupons']) : 0.0);
      return gross - disc - coup;
    }
    if (z != null && z.containsKey('net_sales')) {
      return parseNum(z['net_sales']);
    }
    return totalShiftRevenue;
  }

  /// Final collection including GST and round-off adjustments.
  double get zReportTotalCollection {
    double parseNum(dynamic v) =>
        v is num ? v.toDouble() : (double.tryParse('${v ?? 0}') ?? 0.0);

    final z = zReportRevenue;
    if (z != null &&
        (z.containsKey('gross_sales') ||
            z.containsKey('discount') ||
            z.containsKey('coupons') ||
            z.containsKey('gst'))) {
      final gst = parseNum(z['gst']);
      final ro = z.containsKey('round_off') ? parseNum(z['round_off']) : roundOff;
      return zReportNetSales + gst + ro;
    }
    return totalCollection;
  }

  factory CashShiftModel.fromJson(Map<String, dynamic> json) {
    double parseDouble(dynamic v, [double fallback = 0.0]) {
      if (v == null) return fallback;
      if (v is num) return v.toDouble();
      return double.tryParse(v.toString()) ?? fallback;
    }

    int parseInt(dynamic v, [int fallback = 0]) {
      if (v == null) return fallback;
      if (v is int) return v;
      return int.tryParse(v.toString()) ?? fallback;
    }

    DateTime parseDate(dynamic v) {
      if (v == null) return DateTime.now();
      if (v is DateTime) return v;
      try {
        return DateTime.parse(v.toString()).toLocal();
      } catch (_) {
        return DateTime.now();
      }
    }

    Map<String, dynamic>? parseDenoms(dynamic v) {
      if (v == null) return null;
      if (v is Map) return Map<String, dynamic>.from(v);
      if (v is String && v.isNotEmpty) {
        try {
          final decoded = jsonDecode(v);
          if (decoded is Map) return Map<String, dynamic>.from(decoded);
        } catch (_) {}
      }
      return null;
    }

    // Merge live fields if present
    final cashSales = json.containsKey('live_cash_sales')
        ? parseDouble(json['live_cash_sales'])
        : parseDouble(json['total_cash_sales']);
    final cashRefunds = json.containsKey('live_cash_refunds')
        ? parseDouble(json['live_cash_refunds'])
        : parseDouble(json['total_cash_refunds']);
    final cashIn = json.containsKey('live_cash_in')
        ? parseDouble(json['live_cash_in'])
        : parseDouble(json['total_cash_in']);
    final cashOut = json.containsKey('live_cash_out')
        ? parseDouble(json['live_cash_out'])
        : parseDouble(json['total_cash_out']);

    final rawZRev = json['z_report_revenue'] is Map
        ? Map<String, dynamic>.from(json['z_report_revenue'] as Map)
        : null;
    final rOff = json.containsKey('round_off')
        ? parseDouble(json['round_off'])
        : (rawZRev != null ? parseDouble(rawZRev['round_off']) : 0.0);
    final rUp = json.containsKey('round_up')
        ? parseDouble(json['round_up'])
        : (rawZRev != null ? parseDouble(rawZRev['round_up']) : 0.0);
    final rDown = json.containsKey('round_down')
        ? parseDouble(json['round_down'])
        : (rawZRev != null ? parseDouble(rawZRev['round_down']) : 0.0);
    final zGross = rawZRev != null ? parseDouble(rawZRev['gross_sales']) : 0.0;
    final zDisc = rawZRev != null ? parseDouble(rawZRev['discount']) : 0.0;
    final zCb = rawZRev != null ? rawZRev['coupon_breakdown'] : null;
    final zCoup = rawZRev != null
        ? (rawZRev.containsKey('coupons')
            ? parseDouble(rawZRev['coupons'])
            : (zCb is Map ? parseDouble(zCb['total_coupons']) : 0.0))
        : 0.0;
    final zGst = rawZRev != null ? parseDouble(rawZRev['gst']) : 0.0;
    final hasZComponents = rawZRev != null &&
        (rawZRev.containsKey('gross_sales') ||
            rawZRev.containsKey('discount') ||
            rawZRev.containsKey('coupons'));
    final zNet = hasZComponents
        ? (zGross - zDisc - zCoup)
        : (rawZRev != null && rawZRev.containsKey('net_sales')
            ? parseDouble(rawZRev['net_sales'])
            : parseDouble(json['net_sales']));
    final tRev = json.containsKey('total_shift_revenue')
        ? parseDouble(json['total_shift_revenue'])
        : (rawZRev != null && rawZRev.containsKey('total_shift_revenue')
            ? parseDouble(rawZRev['total_shift_revenue'])
            : zNet);
    final tColl = hasZComponents
        ? (zNet + zGst + rOff)
        : (json.containsKey('total_collection')
            ? parseDouble(json['total_collection'])
            : (rawZRev != null && rawZRev.containsKey('total_collection')
                ? parseDouble(rawZRev['total_collection'])
                : (tRev + zGst + rOff)));

    return CashShiftModel(
      id: parseInt(json['id']),
      shiftNumber: json['shift_number']?.toString() ?? '',
      businessId: json['business_id']?.toString() ?? '100',
      terminalId: parseInt(json['terminal_id']),
      terminalName: json['terminal_name']?.toString() ?? '',
      terminalType: json['terminal_type']?.toString() ?? 'Primary',
      openedByUserId: parseInt(json['opened_by_user_id']),
      openedByUsername: json['opened_by_username']?.toString() ?? 'Staff',
      closedByUserId: json['closed_by_user_id'] != null
          ? parseInt(json['closed_by_user_id'])
          : null,
      closedByUsername: json['closed_by_username']?.toString(),
      status: json['status']?.toString() ?? 'Open',
      openedAt: parseDate(json['opened_at']),
      closedAt: json['closed_at'] != null ? parseDate(json['closed_at']) : null,
      openingFloat: parseDouble(json['opening_float']),
      totalCashIn: cashIn,
      totalCashOut: cashOut,
      totalCashSales: cashSales,
      totalCashRefunds: cashRefunds,
      totalCardSales: parseDouble(json['total_card_sales'] ?? json['live_card_sales']),
      totalUpiSales: parseDouble(json['total_upi_sales'] ?? json['live_upi_sales']),
      totalCreditsSales: parseDouble(json['total_credits_sales'] ?? json['credits_sales'] ?? json['credits']),
      totalPointsSales: parseDouble(json['total_points_sales'] ?? json['points_sales'] ?? json['points']),
      totalOtherSales: parseDouble(json['total_other_sales'] ?? json['live_other_sales']),
      expectedCash: parseDouble(json['expected_cash']),
      actualCash: json['actual_cash'] != null ? parseDouble(json['actual_cash']) : null,
      discrepancy: json['discrepancy'] != null ? parseDouble(json['discrepancy']) : null,
      denominations: parseDenoms(json['denominations_json'] ?? json['denominations']),
      openingNotes: json['opening_notes']?.toString(),
      closingNotes: json['closing_notes']?.toString(),
      liveCashOrderCount: parseInt(json['live_cash_order_count']),
      liveCashRefundCount: parseInt(json['live_cash_refund_count']),
      liveCreditsOrderCount: parseInt(json['credits_order_count'] ?? json['live_credits_order_count']),
      livePointsOrderCount: parseInt(json['points_order_count'] ?? json['live_points_order_count']),
      totalRefundedOrders: parseInt(json['total_refunded_orders'] ?? json['refunded_order_count']),
      paymentBreakdown: (json['payment_breakdown'] is List)
          ? (json['payment_breakdown'] as List)
              .whereType<Map>()
              .map((e) => ShiftPaymentMethodTotal.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
      refundBreakdown: (json['refund_breakdown'] is List)
          ? (json['refund_breakdown'] as List)
              .whereType<Map>()
              .map((e) => ShiftRefundBreakdownItem.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
      roundOff: rOff,
      roundUp: rUp,
      roundDown: rDown,
      totalShiftRevenue: tRev,
      totalCollection: tColl,
      zReportRevenue: rawZRev,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'shift_number': shiftNumber,
    'business_id': businessId,
    'terminal_id': terminalId,
    'terminal_name': terminalName,
    'terminal_type': terminalType,
    'opened_by_user_id': openedByUserId,
    'opened_by_username': openedByUsername,
    'closed_by_user_id': closedByUserId,
    'closed_by_username': closedByUsername,
    'status': status,
    'opened_at': openedAt.toIso8601String(),
    'closed_at': closedAt?.toIso8601String(),
    'opening_float': openingFloat,
    'total_cash_in': totalCashIn,
    'total_cash_out': totalCashOut,
    'total_cash_sales': totalCashSales,
    'total_cash_refunds': totalCashRefunds,
    'total_card_sales': totalCardSales,
    'total_upi_sales': totalUpiSales,
    'total_credits_sales': totalCreditsSales,
    'credits_sales': totalCreditsSales,
    'credits': totalCreditsSales,
    'credits_order_count': liveCreditsOrderCount,
    'total_points_sales': totalPointsSales,
    'points_sales': totalPointsSales,
    'points': totalPointsSales,
    'points_order_count': livePointsOrderCount,
    'total_other_sales': totalOtherSales,
    'expected_cash': expectedCash,
    'actual_cash': actualCash,
    'discrepancy': discrepancy,
    'round_off': roundOff,
    'round_up': roundUp,
    'round_down': roundDown,
    'total_shift_revenue': totalShiftRevenue,
    'total_collection': totalCollection,
    'z_report_revenue': zReportRevenue,
    'denominations': denominations,
    'opening_notes': openingNotes,
    'closing_notes': closingNotes,
    'total_refunded_orders': totalRefundedOrders,
    'payment_breakdown': paymentBreakdown.map((e) => e.toJson()).toList(),
    'refund_breakdown': refundBreakdown.map((e) => e.toJson()).toList(),
  };
}

/// A mid-shift cash movement ledger row.
class CashFloatTransactionModel {
  final int id;
  final int shiftId;
  final String businessId;
  final int terminalId;
  final String transactionType; // 'Opening Float', 'Cash In', 'Cash Out', 'Safe Drop', 'No Sale', 'Closing Count'
  final double amount;
  final String reason;
  final String? notes;
  final int userId;
  final String username;
  final DateTime createdAt;

  const CashFloatTransactionModel({
    required this.id,
    required this.shiftId,
    required this.businessId,
    required this.terminalId,
    required this.transactionType,
    required this.amount,
    required this.reason,
    this.notes,
    required this.userId,
    required this.username,
    required this.createdAt,
  });

  factory CashFloatTransactionModel.fromJson(Map<String, dynamic> json) {
    final rawAmount = json['amount'];
    final parsedAmount = rawAmount is num
        ? rawAmount.toDouble()
        : double.tryParse(rawAmount?.toString() ?? '') ?? 0.0;
    final parsedDate = json['created_at'] != null
        ? (DateTime.tryParse(json['created_at'].toString())?.toLocal() ?? DateTime.now())
        : DateTime.now();

    return CashFloatTransactionModel(
      id: json['id'] is int ? json['id'] as int : int.tryParse('${json['id']}') ?? 0,
      shiftId: json['shift_id'] is int ? json['shift_id'] as int : int.tryParse('${json['shift_id']}') ?? 0,
      businessId: json['business_id']?.toString() ?? '100',
      terminalId: json['terminal_id'] is int ? json['terminal_id'] as int : int.tryParse('${json['terminal_id']}') ?? 0,
      transactionType: json['transaction_type']?.toString() ?? 'Cash In',
      amount: parsedAmount,
      reason: json['reason']?.toString() ?? '',
      notes: json['notes']?.toString(),
      userId: json['user_id'] is int ? json['user_id'] as int : int.tryParse('${json['user_id']}') ?? 0,
      username: json['username']?.toString() ?? 'Staff',
      createdAt: parsedDate,
    );
  }
}

/// Status payload returned from GET /api/cash-float/status
class CashRegisterStatusModel {
  final bool isOpen;
  final CashShiftModel? activeShift;
  final Map<String, dynamic>? primaryTerminal;
  final bool requestSucceeded;
  final String? errorMessage;

  const CashRegisterStatusModel({
    required this.isOpen,
    this.activeShift,
    this.primaryTerminal,
    this.requestSucceeded = true,
    this.errorMessage,
  });

  factory CashRegisterStatusModel.fromJson(Map<String, dynamic> json) {
    return CashRegisterStatusModel(
      isOpen: json['isOpen'] == true,
      activeShift: json['activeShift'] != null
          ? CashShiftModel.fromJson(Map<String, dynamic>.from(json['activeShift']))
          : null,
      primaryTerminal: json['primaryTerminal'] != null
          ? Map<String, dynamic>.from(json['primaryTerminal'])
          : null,
      requestSucceeded: true,
    );
  }
}

/// Breakdown of uncompleted ('Pending' and 'KitchenIn') orders blocking shift close.
class UncompletedOrdersSummary {
  final int dineInTotal;
  final int dineInPending;
  final int dineInKitchenIn;
  final int takeawayTotal;
  final int takeawayPending;
  final int takeawayKitchenIn;
  final int smartOrderingTotal;
  final int smartOrderingPending;
  final int smartOrderingKitchenIn;
  final int otherTotal;
  final int otherPending;
  final int otherKitchenIn;
  final int total;

  const UncompletedOrdersSummary({
    required this.dineInTotal,
    required this.dineInPending,
    required this.dineInKitchenIn,
    required this.takeawayTotal,
    required this.takeawayPending,
    required this.takeawayKitchenIn,
    this.smartOrderingTotal = 0,
    this.smartOrderingPending = 0,
    this.smartOrderingKitchenIn = 0,
    this.otherTotal = 0,
    this.otherPending = 0,
    this.otherKitchenIn = 0,
    required this.total,
  });

  bool get hasUncompletedOrders => total > 0;

  factory UncompletedOrdersSummary.fromJson(Map<String, dynamic> json) {
    int parseInt(dynamic v) {
      if (v is int) return v;
      if (v is num) return v.toInt();
      return int.tryParse(v?.toString() ?? '') ?? 0;
    }

    final dPending = parseInt(json['dine_in_pending']);
    final dKitchen = parseInt(json['dine_in_kitchen_in']);
    final dTotal = json.containsKey('dine_in_total')
        ? parseInt(json['dine_in_total'])
        : (dPending + dKitchen);

    final tPending = parseInt(json['takeaway_pending']);
    final tKitchen = parseInt(json['takeaway_kitchen_in']);
    final tTotal = json.containsKey('takeaway_total')
        ? parseInt(json['takeaway_total'])
        : (tPending + tKitchen);

    final sPending = parseInt(json['smart_ordering_pending']);
    final sKitchen = parseInt(json['smart_ordering_kitchen_in']);
    final sTotal = json.containsKey('smart_ordering_total')
        ? parseInt(json['smart_ordering_total'])
        : (sPending + sKitchen);

    final oPending = parseInt(json['other_pending']);
    final oKitchen = parseInt(json['other_kitchen_in']);
    final oTotal = json.containsKey('other_total')
        ? parseInt(json['other_total'])
        : (oPending + oKitchen);

    final total = json.containsKey('total')
        ? parseInt(json['total'])
        : (dTotal + tTotal + sTotal + oTotal);

    return UncompletedOrdersSummary(
      dineInTotal: dTotal,
      dineInPending: dPending,
      dineInKitchenIn: dKitchen,
      takeawayTotal: tTotal,
      takeawayPending: tPending,
      takeawayKitchenIn: tKitchen,
      smartOrderingTotal: sTotal,
      smartOrderingPending: sPending,
      smartOrderingKitchenIn: sKitchen,
      otherTotal: oTotal,
      otherPending: oPending,
      otherKitchenIn: oKitchen,
      total: total,
    );
  }
}

