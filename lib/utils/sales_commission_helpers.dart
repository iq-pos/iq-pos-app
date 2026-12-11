import 'dart:collection';
import 'package:flutter/material.dart';
import '../services/sales_commission_service.dart';
import '../widgets/sales_commission_chart.dart';

/// Allowed date presets for Sales Commission and Staff Sales Commission.
enum CommissionDateFilter {
  today('Today'),
  yesterday('Yesterday'),
  last7Days('Last 7 Days'),
  customDate('Custom Date');

  const CommissionDateFilter(this.label);
  final String label;
}

const List<String> _kShortMonthNames = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Accessible distinct palette for the Staff Commission Pie Chart slices.
const List<Color> kStaffPieChartPalette = <Color>[
  Color(0xFF16A34A), // Emerald green
  Color(0xFF2563EB), // Royal blue
  Color(0xFFF59E0B), // Amber
  Color(0xFF9333EA), // Purple
  Color(0xFF0D9488), // Teal
  Color(0xFFEA580C), // Orange
  Color(0xFFDB2777), // Rose
  Color(0xFF0284C7), // Sky blue
  Color(0xFF65A30D), // Lime
  Color(0xFF4F46E5), // Indigo
];

/// Formats [date] as `06 Dec 2026`.
String formatCommissionFullDate(DateTime date) {
  final day = date.day.toString().padLeft(2, '0');
  final month = _kShortMonthNames[date.month - 1];
  return '$day $month ${date.year}';
}

/// Formats [date] as `06 Dec`.
String formatCommissionDayMonth(DateTime date) {
  final day = date.day.toString().padLeft(2, '0');
  final month = _kShortMonthNames[date.month - 1];
  return '$day $month';
}

/// Resolves inclusive local start/end boundaries for [filter].
({DateTime startDate, DateTime endDate}) dateRangeForCommissionFilter(
  CommissionDateFilter filter, {
  DateTime? now,
  DateTimeRange? customRange,
}) {
  final anchor = now ?? DateTime.now();
  final startOfToday = DateTime(anchor.year, anchor.month, anchor.day);
  final endOfToday = DateTime(
    anchor.year,
    anchor.month,
    anchor.day,
    23,
    59,
    59,
  );

  switch (filter) {
    case CommissionDateFilter.today:
      return (startDate: startOfToday, endDate: endOfToday);
    case CommissionDateFilter.yesterday:
      final startOfYesterday = startOfToday.subtract(const Duration(days: 1));
      final endOfYesterday = DateTime(
        startOfYesterday.year,
        startOfYesterday.month,
        startOfYesterday.day,
        23,
        59,
        59,
      );
      return (startDate: startOfYesterday, endDate: endOfYesterday);
    case CommissionDateFilter.last7Days:
      return (
        startDate: startOfToday.subtract(const Duration(days: 6)),
        endDate: endOfToday,
      );
    case CommissionDateFilter.customDate:
      final range = customRange ??
          DateTimeRange(start: startOfToday, end: endOfToday);
      return (
        startDate: DateTime(
          range.start.year,
          range.start.month,
          range.start.day,
        ),
        endDate: DateTime(
          range.end.year,
          range.end.month,
          range.end.day,
          23,
          59,
          59,
        ),
      );
  }
}

/// Compact display label for the existing POS Date Range trigger button,
/// matching `dd MMM yyyy  ->  dd MMM yyyy` used in Reports / Cash Shifts.
String formatCommissionDateTriggerLabel(
  CommissionDateFilter filter, {
  DateTime? now,
  DateTimeRange? customRange,
}) {
  final range = dateRangeForCommissionFilter(
    filter,
    now: now,
    customRange: customRange,
  );
  final startStr = formatCommissionFullDate(range.startDate);
  final endStr = formatCommissionFullDate(range.endDate);
  if (startStr == endStr) {
    return startStr;
  }
  return '$startStr  \u2192  $endStr';
}

/// Short context label for section headings (`Today`, `Yesterday`, etc.).
String formatCommissionFilterShortLabel(
  CommissionDateFilter filter, {
  DateTimeRange? customRange,
}) {
  if (filter == CommissionDateFilter.customDate && customRange != null) {
    final s = formatCommissionDayMonth(customRange.start);
    final e = formatCommissionDayMonth(customRange.end);
    return s == e ? formatCommissionFullDate(customRange.start) : '$s - $e';
  }
  return filter.label;
}

/// Header date display for the staff profile strip.
String formatCommissionBannerDateLabel(
  CommissionDateFilter filter, {
  DateTime? now,
  DateTimeRange? customRange,
}) {
  final anchor = now ?? DateTime.now();
  final range = dateRangeForCommissionFilter(
    filter,
    now: anchor,
    customRange: customRange,
  );
  final startStr = formatCommissionFullDate(range.startDate);
  final endStr = formatCommissionFullDate(range.endDate);
  if (startStr == endStr) {
    return 'Date : $startStr (${filter.label})';
  }
  return 'Date : $startStr – $endStr (${filter.label})';
}

/// Formats an order number consistently with a leading `#`.
String formatCommissionOrderNumber(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '#-';
  return trimmed.startsWith('#') ? trimmed : '#$trimmed';
}

/// Normalizes backend order types (`DineIn`, `QuickSale`, etc.) into display labels.
String normalizeCommissionOrderType(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return 'Other';
  final normalized = trimmed.toLowerCase().replaceAll(RegExp(r'[\s_-]+'), '');
  switch (normalized) {
    case 'dinein':
      return 'Dine-In';
    case 'quicksale':
    case 'pos':
      return 'Quick Sale';
    case 'takeaway':
    case 'pickup':
      return 'Takeaway';
    case 'delivery':
      return 'Delivery';
    default:
      return trimmed;
  }
}

/// Resolves the primary "Item / Source" label displayed in the Staff Commission
/// breakdown table (`Product Name`, `Category Name`, or `'Order Rule'`).
String resolveCommissionItemSource(CommissionLedgerEntry entry) {
  final product = entry.productName?.trim();
  if (product != null && product.isNotEmpty) return product;
  final category = entry.categoryName?.trim();
  if (category != null && category.isNotEmpty) return category;
  return 'Order Rule';
}

/// Resolves the human-readable "Commission Name" for a ledger entry:
/// - `business_config` -> `'Business Commission'`
/// - `staff_user` / `staff_*` / `user` -> `'Staff Commission'`
/// - `product_group` / `category_group` / others -> the commission group name only.
String resolveCommissionDisplayName(CommissionLedgerEntry entry) {
  final src = entry.ruleSource.trim().toLowerCase();
  if (src == 'business_config' || src == 'business') {
    return 'Business Commission';
  }
  if (src == 'staff_user' || src == 'user' || src.startsWith('staff')) {
    return 'Staff Commission';
  }
  final group = entry.groupName?.trim();
  if (group != null && group.isNotEmpty) {
    return group;
  }
  final category = entry.categoryName?.trim();
  if (category != null && category.isNotEmpty) {
    return category;
  }
  return 'Commission Group';
}

/// Slice data for the dashboard Staff Commission Pie Chart.
class StaffCommissionPieSlice {
  const StaffCommissionPieSlice({
    required this.userId,
    required this.staffName,
    required this.role,
    required this.amount,
    required this.percentage,
    required this.color,
  });

  final int userId;
  final String staffName;
  final String role;
  final double amount;
  final double percentage;
  final Color color;
}

/// Builds deterministic sorted pie slices for staff members with positive earnings.
List<StaffCommissionPieSlice> buildStaffCommissionPieSlices(
  List<StaffCommissionSummary> staffList,
) {
  final sorted = staffList
      .where((s) => s.totalCommissionAmount > 0)
      .toList(growable: false)
    ..sort(
      (a, b) => b.totalCommissionAmount.compareTo(a.totalCommissionAmount),
    );

  final total = sorted.fold<double>(
    0.0,
    (sum, s) => sum + s.totalCommissionAmount,
  );
  if (sorted.isEmpty || total <= 0) {
    return const <StaffCommissionPieSlice>[];
  }

  return List<StaffCommissionPieSlice>.generate(
    sorted.length,
    (index) {
      final staff = sorted[index];
      final pct = (staff.totalCommissionAmount / total) * 100.0;
      return StaffCommissionPieSlice(
        userId: staff.userId,
        staffName: staff.username,
        role: staff.role,
        amount: staff.totalCommissionAmount,
        percentage: pct,
        color: kStaffPieChartPalette[index % kStaffPieChartPalette.length],
      );
    },
    growable: false,
  );
}

/// Represents all commission ledger rules applied to a single order for a staff member.
class StaffOrderCommissionGroup {
  const StaffOrderCommissionGroup({
    required this.orderId,
    required this.orderNumber,
    required this.displayOrderNumber,
    required this.rawOrderType,
    required this.orderTypeLabel,
    required this.productValue,
    required this.commissionAmount,
    required this.createdAt,
    required this.entries,
  });

  final int orderId;
  final String orderNumber;
  final String displayOrderNumber;
  final String rawOrderType;
  final String orderTypeLabel;
  final double productValue;
  final double commissionAmount;
  final String? createdAt;
  final List<CommissionLedgerEntry> entries;
}

/// Groups flat [CommissionLedgerEntry] rows into distinct per-order summaries,
/// preserving the backend's newest-first ordering.
List<StaffOrderCommissionGroup> groupCommissionEntriesByOrder(
  List<CommissionLedgerEntry> entries,
) {
  final grouped = LinkedHashMap<String, List<CommissionLedgerEntry>>();
  for (final entry in entries) {
    final key =
        entry.orderId != 0 ? 'id:${entry.orderId}' : 'num:${entry.orderNumber}';
    grouped.putIfAbsent(key, () => <CommissionLedgerEntry>[]).add(entry);
  }

  return grouped.values.map((group) {
    final first = group.first;
    final maxGrandTotal = group.fold<double>(
      0.0,
      (best, item) => item.orderGrandTotal > best ? item.orderGrandTotal : best,
    );
    final eligibleSum = group.fold<double>(
      0.0,
      (sum, item) => sum + item.eligibleAmount,
    );
    final totalCommission = group.fold<double>(
      0.0,
      (sum, item) => sum + item.commissionAmount,
    );

    return StaffOrderCommissionGroup(
      orderId: first.orderId,
      orderNumber: first.orderNumber,
      displayOrderNumber: formatCommissionOrderNumber(first.orderNumber),
      rawOrderType: first.orderType,
      orderTypeLabel: normalizeCommissionOrderType(first.orderType),
      productValue: maxGrandTotal > 0 ? maxGrandTotal : eligibleSum,
      commissionAmount: totalCommission,
      createdAt: first.createdAt,
      entries: List<CommissionLedgerEntry>.unmodifiable(group),
    );
  }).toList(growable: false);
}

/// Extra order type entry beyond Dine-In and Quick Sale.
class OrderTypeCommissionItem {
  const OrderTypeCommissionItem({
    required this.label,
    required this.amount,
  });

  final String label;
  final double amount;
}

/// Order-type commission split for the right-hand card on the details screen.
class OrderTypeCommissionBreakdown {
  const OrderTypeCommissionBreakdown({
    required this.dineInAmount,
    required this.quickSaleAmount,
    required this.otherTypes,
    required this.totalAmount,
  });

  final double dineInAmount;
  final double quickSaleAmount;
  final List<OrderTypeCommissionItem> otherTypes;
  final double totalAmount;
}

/// Computes commission totals grouped by normalized order type.
OrderTypeCommissionBreakdown computeOrderTypeBreakdown(
  List<CommissionLedgerEntry> entries, {
  double? authoritativeTotal,
}) {
  final totals = LinkedHashMap<String, double>();
  var entriesSum = 0.0;
  for (final entry in entries) {
    final label = normalizeCommissionOrderType(entry.orderType);
    totals[label] = (totals[label] ?? 0.0) + entry.commissionAmount;
    entriesSum += entry.commissionAmount;
  }

  final dineInAmount = totals['Dine-In'] ?? 0.0;
  final quickSaleAmount = totals['Quick Sale'] ?? 0.0;
  final otherTypes = totals.entries
      .where(
        (e) =>
            e.key != 'Dine-In' &&
            e.key != 'Quick Sale' &&
            e.value.abs() > 0.0001,
      )
      .map((e) => OrderTypeCommissionItem(label: e.key, amount: e.value))
      .toList(growable: false);

  return OrderTypeCommissionBreakdown(
    dineInAmount: dineInAmount,
    quickSaleAmount: quickSaleAmount,
    otherTypes: otherTypes,
    totalAmount: authoritativeTotal ?? entriesSum,
  );
}

/// Builds 7 consecutive daily [CommissionChartPoint] entries ending on [endDate].
List<CommissionChartPoint> buildLast7DaysCommissionPoints(
  List<CommissionLedgerEntry> entries, {
  DateTime? endDate,
}) {
  final anchor = endDate ?? DateTime.now();
  final endDay = DateTime(anchor.year, anchor.month, anchor.day);

  final commissionByDay = <DateTime, double>{};
  final orderSalesByDay = <DateTime, Map<String, double>>{};

  for (final entry in entries) {
    final rawCreatedAt = entry.createdAt;
    if (rawCreatedAt == null || rawCreatedAt.trim().isEmpty) continue;
    final parsed = DateTime.tryParse(rawCreatedAt)?.toLocal();
    if (parsed == null) continue;
    final dayKey = DateTime(parsed.year, parsed.month, parsed.day);
    commissionByDay[dayKey] =
        (commissionByDay[dayKey] ?? 0.0) + entry.commissionAmount;

    final orderKey =
        entry.orderId != 0 ? 'id:${entry.orderId}' : 'num:${entry.orderNumber}';
    final dayOrders =
        orderSalesByDay.putIfAbsent(dayKey, () => <String, double>{});
    final currentOrderSales = dayOrders[orderKey] ?? 0.0;
    if (entry.orderGrandTotal > currentOrderSales) {
      dayOrders[orderKey] = entry.orderGrandTotal;
    }
  }

  final points = <CommissionChartPoint>[];
  for (var offset = 6; offset >= 0; offset--) {
    final day = endDay.subtract(Duration(days: offset));
    final amount = commissionByDay[day] ?? 0.0;
    final daySalesMap = orderSalesByDay[day];
    final salesTotal = daySalesMap == null
        ? 0.0
        : daySalesMap.values.fold<double>(0.0, (s, v) => s + v);
    final pct = salesTotal > 0 ? (amount / salesTotal) * 100.0 : 0.0;

    points.add(
      CommissionChartPoint(
        label: formatCommissionDayMonth(day),
        amount: amount,
        percentage: pct,
      ),
    );
  }
  return points;
}
