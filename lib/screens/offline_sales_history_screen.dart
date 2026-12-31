import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../data/order_sqlite.dart';
import '../models/floor_table_model.dart';
import '../models/stock_record_model.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/offline_sync_service.dart';
import '../services/order_service.dart';
import '../state/floor_plan_state.dart';
import '../utils/currency.dart';
import '../widgets/cart_item_note_dialog.dart';
import '../widgets/offline_mode_dialog.dart';

/// Displays locally stored offline orders with statuses (Pending, Syncing,
/// Failed, Omitted – Table Occupied, Synced), order details, manual retry,
/// and omitted-table conflict resolution.
class OfflineSalesHistoryScreen extends StatefulWidget {
  const OfflineSalesHistoryScreen({super.key});

  @override
  State<OfflineSalesHistoryScreen> createState() =>
      _OfflineSalesHistoryScreenState();
}

class _OfflineStatusOption {
  final String value;
  final String label;
  final Color bg;
  final Color fg;
  final IconData icon;

  const _OfflineStatusOption({
    required this.value,
    required this.label,
    required this.bg,
    required this.fg,
    required this.icon,
  });
}

const List<_OfflineStatusOption> _kOfflineStatusOptions = [
  _OfflineStatusOption(
    value: 'All',
    label: 'All',
    bg: AppConstants.posGreenLight,
    fg: AppConstants.posGreenDark,
    icon: Icons.layers_outlined,
  ),
  _OfflineStatusOption(
    value: 'pending',
    label: 'Pending',
    bg: Color(0xFFFFF7ED),
    fg: Color(0xFFB45309),
    icon: Icons.schedule_rounded,
  ),
  _OfflineStatusOption(
    value: 'out_of_stock',
    label: 'Out of Stock – Please Update Order',
    bg: Color(0xFFFEF2F2),
    fg: AppConstants.posRed,
    icon: Icons.inventory_2_outlined,
  ),
  _OfflineStatusOption(
    value: 'failed',
    label: 'Failed',
    bg: Color(0xFFFEF2F2),
    fg: AppConstants.posRed,
    icon: Icons.error_outline_rounded,
  ),
  _OfflineStatusOption(
    value: 'omitted_table_occupied',
    label: 'Omitted – Table Occupied',
    bg: Color(0xFFFFFBEB),
    fg: Color(0xFF92400E),
    icon: Icons.table_restaurant_outlined,
  ),
  _OfflineStatusOption(
    value: 'omitted_subterminal_modified',
    label: 'Omitted – Modified Online',
    bg: Color(0xFFFFFBEB),
    fg: Color(0xFF92400E),
    icon: Icons.sync_problem_rounded,
  ),
  _OfflineStatusOption(
    value: 'omitted_order_closed',
    label: 'Omitted – Closed Online',
    bg: Color(0xFFFFFBEB),
    fg: Color(0xFF92400E),
    icon: Icons.receipt_long_outlined,
  ),
  _OfflineStatusOption(
    value: 'synced',
    label: 'Synced',
    bg: AppConstants.posGreenLight,
    fg: AppConstants.posGreenDark,
    icon: Icons.check_circle_outline_rounded,
  ),
];

_OfflineStatusOption _statusMeta(String status) {
  final s = status.toLowerCase();
  if (s == 'syncing') {
    return const _OfflineStatusOption(
      value: 'syncing',
      label: 'Syncing',
      bg: Color(0xFFEFF6FF),
      fg: Color(0xFF1D4ED8),
      icon: Icons.sync_rounded,
    );
  }
  for (final opt in _kOfflineStatusOptions) {
    if (opt.value.toLowerCase() == s) return opt;
  }
  return _kOfflineStatusOptions[1]; // pending fallback
}

String _formatOrderTypeLabel(String raw) {
  final t = raw.trim();
  if (t == 'QuickSale') return 'Quick Sale';
  if (t == 'DineIn') return 'Dine-In';
  return t.isEmpty ? 'Quick Sale' : t;
}

String _formatTimestamp(String raw) {
  final localDate = DateTime.tryParse(raw)?.toLocal();
  if (localDate == null) return raw;
  return '${localDate.year}-${localDate.month.toString().padLeft(2, '0')}-${localDate.day.toString().padLeft(2, '0')} '
      '${localDate.hour.toString().padLeft(2, '0')}:${localDate.minute.toString().padLeft(2, '0')}';
}

class _OfflineSalesHistoryScreenState extends State<OfflineSalesHistoryScreen> {
  final TextEditingController _searchCtrl = TextEditingController();

  List<Map<String, dynamic>> _orders = [];
  bool _loading = true;
  String _statusFilter = 'All';
  String _orderTypeFilter = 'All';
  int _page = 1;
  int _total = 0;
  bool _hasMore = false;

  @override
  void initState() {
    super.initState();
    _loadOrders(resetPage: true);
    AppModeController.instance.pendingQueueCount.addListener(_onQueueChanged);
    AppModeController.instance.omittedConflictCount.addListener(_onQueueChanged);
    AppModeController.instance.failedQueueCount.addListener(_onQueueChanged);
    AppModeController.instance.outOfStockQueueCount.addListener(_onQueueChanged);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    AppModeController.instance.pendingQueueCount.removeListener(_onQueueChanged);
    AppModeController.instance.omittedConflictCount.removeListener(_onQueueChanged);
    AppModeController.instance.failedQueueCount.removeListener(_onQueueChanged);
    AppModeController.instance.outOfStockQueueCount.removeListener(_onQueueChanged);
    super.dispose();
  }

  void _onQueueChanged() {
    if (mounted) _loadOrders();
  }

  bool get _hasActiveFilters =>
      _statusFilter != 'All' ||
      _orderTypeFilter != 'All' ||
      _searchCtrl.text.trim().isNotEmpty;

  void _clearFilters() {
    _searchCtrl.clear();
    _statusFilter = 'All';
    _orderTypeFilter = 'All';
    _loadOrders(resetPage: true);
  }

  Future<void> _loadOrders({bool resetPage = false}) async {
    if (resetPage) _page = 1;
    setState(() => _loading = true);
    final bizId = await AuthService.instance.getBusinessId();
    final locId = await AuthService.instance.getLocationId();
    final res = await OrderSqlite.instance.getOfflineOrdersHistory(
      businessId: bizId,
      locationId: locId,
      syncStatus: _statusFilter == 'All' ? null : _statusFilter,
      orderType: _orderTypeFilter == 'All' ? null : _orderTypeFilter,
      search: _searchCtrl.text.trim(),
      page: _page,
      limit: 50,
    );
    if (!mounted) return;
    setState(() {
      _orders = (res['orders'] as List<Map<String, dynamic>>?) ?? [];
      _total = AppConstants.parseInt(res['total']);
      _hasMore = res['has_more'] == true;
      _loading = false;
    });
  }

  Future<void> _syncNow() async {
    if (AppModeController.instance.isOfflineMode) {
      await showSwitchPosModeDialog(
        context,
        onOpenOfflineHistory: () {},
      );
      await _loadOrders();
      return;
    }

    final report = await OfflineSyncService.instance.synchronizeAndSwitchOnline(
      retryFailedOrders: true,
      retryOutOfStockOrders: true,
      switchModeOnSuccess: false,
    );
    if (!mounted) return;
    if (report.outOfStockCount > 0 ||
        report.omittedCount > 0 ||
        report.failedCount > 0) {
      await showDialog<void>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.5),
        builder: (ctx) => OfflineSyncNoticesDialog(report: report),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(report.message),
          backgroundColor:
              report.ok ? AppConstants.posGreen : const Color(0xFFD97706),
        ),
      );
    }
    await _loadOrders();
  }

  Future<void> _retryFailedSingle(Map<String, dynamic> order) async {
    final uuid = order['client_order_uuid']?.toString() ?? '';
    if (uuid.isEmpty) return;
    final bizId = await AuthService.instance.getBusinessId();
    await OrderSqlite.instance.updateOrderSyncOutcome(
      clientOrderUuid: uuid,
      syncStatus: 'pending',
      syncError: null,
      businessId: bizId,
    );
    if (!mounted) return;
    final report = await OfflineSyncService.instance.synchronizeAndSwitchOnline(
      retryFailedOrders: true,
      retryOutOfStockOrders: false,
      switchModeOnSuccess: false,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(report.message),
        backgroundColor:
            report.ok ? AppConstants.posGreen : const Color(0xFFD97706),
      ),
    );
    await _loadOrders();
  }

  Future<void> _reassignOmittedTable(Map<String, dynamic> order) async {
    final uuid = order['client_order_uuid']?.toString() ?? '';
    if (uuid.isEmpty) return;
    await FloorPlanState.instance.ensureLoaded();
    await FloorPlanState.instance.refresh();
    if (!mounted) return;

    final floors = FloorPlanState.instance.floors;
    final availableTables = <TableModel>[];
    for (final f in floors) {
      for (final t in FloorPlanState.instance.tablesForFloor(f.id)) {
        if (t.status.trim() == 'Available') {
          availableTables.add(t);
        }
      }
    }

    if (availableTables.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No Available tables right now on the server.'),
          backgroundColor: AppConstants.posOrange,
        ),
      );
      return;
    }

    final picked = await showDialog<TableModel>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Reassign Omitted Order to Available Table',
          style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        content: SizedBox(
          width: 360,
          height: 300,
          child: ListView.separated(
            itemCount: availableTables.length,
            separatorBuilder: (_, _) => const SizedBox(height: 6),
            itemBuilder: (_, idx) {
              final t = availableTables[idx];
              return ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: const BorderSide(color: AppConstants.posBorder),
                ),
                leading: const Icon(Icons.table_restaurant_rounded,
                    color: AppConstants.posGreen),
                title: Text(t.tableName,
                    style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                subtitle: Text(t.floorName ?? ''),
                onTap: () => Navigator.of(ctx).pop(t),
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );

    if (picked == null) return;
    final bizId = await AuthService.instance.getBusinessId();
    await OrderSqlite.instance.reassignAndRetryOmittedOrder(
      clientOrderUuid: uuid,
      newTableId: picked.id,
      newTableName: picked.tableName,
      newFloorId: picked.floorId,
      newFloorName: picked.floorName,
      businessId: bizId,
    );
    await _retryFailedSingle({...order, 'client_order_uuid': uuid});
  }

  Future<void> _discardConflict(Map<String, dynamic> order) async {
    final uuid = order['client_order_uuid']?.toString() ?? '';
    if (uuid.isEmpty) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Discard Local Offline Order?',
          style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        content: Text(
          'Order ${order['offline_order_number'] ?? order['order_number']} will be permanently deleted from local offline storage.',
          style: GoogleFonts.inter(
            fontSize: 13.5,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posRed,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    final bizId = await AuthService.instance.getBusinessId();
    await OrderSqlite.instance.clearOfflineOrderByUuid(uuid, businessId: bizId);
    await _loadOrders();
  }

  void _showOrderDetails(Map<String, dynamic> order) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (ctx) => _OfflineOrderDetailsDialog(
        initialOrder: order,
        onSaved: () async {
          await _loadOrders();
        },
        onRetrySingleOrder: (updatedOrder) async {
          await _retryFailedSingle(updatedOrder);
        },
      ),
    );
  }

  Widget _buildStatusDropdown() {
    final active = _statusMeta(_statusFilter);
    final isAll = _statusFilter == 'All';

    return PopupMenuButton<String>(
      key: const Key('offline_status_filter_dropdown'),
      tooltip: 'Filter by status',
      position: PopupMenuPosition.under,
      offset: const Offset(0, 6),
      color: Colors.white,
      surfaceTintColor: Colors.white,
      elevation: 10,
      constraints: const BoxConstraints(minWidth: 295, maxWidth: 340),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppConstants.posBorderMedium),
      ),
      onSelected: (value) {
        if (value == _statusFilter) return;
        _statusFilter = value;
        _loadOrders(resetPage: true);
      },
      itemBuilder: (ctx) => [
        PopupMenuItem<String>(
          enabled: false,
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Text(
            'FILTER BY STATUS',
            style: GoogleFonts.inter(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.6,
              color: AppConstants.posTextLight,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
        const PopupMenuDivider(height: 1),
        for (final opt in _kOfflineStatusOptions)
          PopupMenuItem<String>(
            value: opt.value,
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: _statusFilter == opt.value
                    ? opt.bg
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: opt.bg,
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(
                        color: opt.fg.withValues(alpha: 0.22),
                      ),
                    ),
                    child: Icon(opt.icon, size: 13.5, color: opt.fg),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      opt.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: _statusFilter == opt.value
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: _statusFilter == opt.value
                            ? opt.fg
                            : AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  if (_statusFilter == opt.value) ...[
                    const SizedBox(width: 6),
                    Icon(Icons.check_rounded, size: 16, color: opt.fg),
                  ],
                ],
              ),
            ),
          ),
      ],
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: isAll ? const Color(0xFFF8FAFC) : active.bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isAll
                ? AppConstants.posBorderMedium
                : active.fg.withValues(alpha: 0.35),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isAll ? Icons.filter_list_rounded : active.icon,
              size: 16,
              color: isAll ? AppConstants.posTextMedium : active.fg,
            ),
            const SizedBox(width: 7),
            Text(
              'Status:',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: isAll
                    ? AppConstants.posTextMedium
                    : active.fg.withValues(alpha: 0.85),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(width: 5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 210),
              child: Text(
                active.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: isAll ? AppConstants.posTextDark : active.fg,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: isAll ? AppConstants.posTextMedium : active.fg,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOrderTypeDropdown() {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: const Key('offline_order_type_filter_dropdown'),
          value: _orderTypeFilter,
          icon: const Icon(
            Icons.keyboard_arrow_down_rounded,
            size: 18,
            color: AppConstants.posTextMedium,
          ),
          borderRadius: BorderRadius.circular(12),
          dropdownColor: Colors.white,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          items: const [
            DropdownMenuItem(value: 'All', child: Text('All Types')),
            DropdownMenuItem(value: 'QuickSale', child: Text('Quick Sale')),
            DropdownMenuItem(value: 'DineIn', child: Text('Dine-In')),
          ],
          onChanged: (v) {
            if (v == null || v == _orderTypeFilter) return;
            _orderTypeFilter = v;
            _loadOrders(resetPage: true);
          },
        ),
      ),
    );
  }

  Widget _buildWholeHeaderCard() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppConstants.posBorder),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top header section: title left, action buttons right
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: LayoutBuilder(
              builder: (_, constraints) {
                final titleBlock = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: AppConstants.posGreenLight,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppConstants.posGreenBorder),
                      ),
                      child: const Icon(
                        Icons.offline_pin_rounded,
                        color: AppConstants.posGreenDark,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Offline Sales History',
                                style: GoogleFonts.inter(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                  color: AppConstants.posTextDark,
                                  letterSpacing: -0.3,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: AppConstants.posBorderMedium,
                                  ),
                                ),
                                child: Text(
                                  '$_total ${_total == 1 ? 'order' : 'orders'}',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Locally stored Dine-In and Quick Sale orders awaiting or completed offline synchronization.',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                  ],
                );

                final actionButtons = Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      height: 40,
                      child: OutlinedButton.icon(
                        key: const Key('offline_history_refresh_btn'),
                        onPressed: () => _loadOrders(resetPage: true),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppConstants.posTextDark,
                          backgroundColor: Colors.white,
                          side: const BorderSide(
                            color: AppConstants.posBorderMedium,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: const Icon(Icons.refresh_rounded, size: 17),
                        label: Text(
                          'Refresh',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ),
                    SizedBox(
                      height: 40,
                      child: ElevatedButton.icon(
                        key: const Key('offline_history_sync_btn'),
                        onPressed: _syncNow,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppConstants.posGreen,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        icon: const Icon(Icons.sync_rounded, size: 17),
                        label: Text(
                          'Sync Pending',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ),
                  ],
                );

                if (constraints.maxWidth < 740) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      titleBlock,
                      const SizedBox(height: 14),
                      Align(
                        alignment: Alignment.centerRight,
                        child: actionButtons,
                      ),
                    ],
                  );
                }

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(child: titleBlock),
                    const SizedBox(width: 16),
                    actionButtons,
                  ],
                );
              },
            ),
          ),

          const Divider(height: 1, color: AppConstants.posBorder),

          // Filter toolbar inside the Whole Header Card
          Container(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
            decoration: const BoxDecoration(
              color: Color(0xFFFBFCFD),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
            ),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 260,
                  height: 40,
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _loadOrders(resetPage: true),
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    decoration: InputDecoration(
                      hintText: 'Search order #, table, customer...',
                      hintStyle: GoogleFonts.inter(
                        fontSize: 12.5,
                        color: AppConstants.posTextLight,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: AppConstants.posTextMedium,
                      ),
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              tooltip: 'Clear search',
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: AppConstants.posTextMedium,
                              ),
                              onPressed: () {
                                _searchCtrl.clear();
                                _loadOrders(resetPage: true);
                              },
                            )
                          : null,
                      filled: true,
                      fillColor: Colors.white,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(
                          color: AppConstants.posBorderMedium,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(
                          color: AppConstants.posGreen,
                          width: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
                _buildStatusDropdown(),
                _buildOrderTypeDropdown(),
                if (_hasActiveFilters)
                  TextButton.icon(
                    onPressed: _clearFilters,
                    style: TextButton.styleFrom(
                      foregroundColor: AppConstants.posTextMedium,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                    ),
                    icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                    label: Text(
                      'Reset',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderRow(
    Map<String, dynamic> order, {
    required bool isWide,
    double statusColWidth = 372.0,
  }) {
    final orderNum = order['offline_order_number']?.toString() ??
        order['order_number']?.toString() ??
        'ORD-OFF';
    final syncStatus = order['sync_status']?.toString() ?? 'pending';
    final meta = _statusMeta(syncStatus);
    final orderType = order['order_type']?.toString() ?? 'QuickSale';
    final orderTypeLabel = _formatOrderTypeLabel(orderType);
    final isDineIn = orderType == 'DineIn';
    final payment = order['payment_method']?.toString() ?? 'Cash';
    final total = AppConstants.parseDouble(
      order['grand_total'] ?? order['total_amount'],
    );
    final itemsCount = (order['items'] as List?)?.length ?? 0;
    final tableName = order['table_name']?.toString().trim() ?? '';
    final customerName = order['customer_name']?.toString().trim() ?? '';
    final rawDate = order['offline_created_at']?.toString() ??
        order['created_at']?.toString() ??
        '';
    final dateLabel = _formatTimestamp(rawDate);
    final syncError = order['sync_error']?.toString().trim() ?? '';

    Widget? buildActionWidget() {
      if (syncStatus == 'out_of_stock') {
        return OutlinedButton(
          onPressed: () => _showOrderDetails(order),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppConstants.posRed,
            backgroundColor: const Color(0xFFFEF2F2),
            side: const BorderSide(color: Color(0xFFFECACA)),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            minimumSize: const Size(0, 32),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          child: Text(
            'Update Order',
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        );
      }
      if (syncStatus == 'omitted_table_occupied' ||
          syncStatus == 'omitted_subterminal_modified' ||
          syncStatus == 'omitted_order_closed') {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (syncStatus == 'omitted_table_occupied')
              TextButton(
                onPressed: () => _reassignOmittedTable(order),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF92400E),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 32),
                ),
                child: Text(
                  'Reassign Table',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            IconButton(
              tooltip: 'Discard local conflict',
              onPressed: () => _discardConflict(order),
              icon: const Icon(
                Icons.delete_outline_rounded,
                color: AppConstants.posRed,
                size: 19,
              ),
            ),
          ],
        );
      }
      if (syncStatus == 'failed') {
        return OutlinedButton.icon(
          onPressed: () => _retryFailedSingle(order),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppConstants.posGreenDark,
            backgroundColor: AppConstants.posGreenLight,
            side: const BorderSide(color: AppConstants.posGreenBorder),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            minimumSize: const Size(0, 32),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          icon: const Icon(Icons.replay_rounded, size: 15),
          label: Text(
            'Retry',
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        );
      }
      return null;
    }

    final actionWidget = buildActionWidget();

    final paymentBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            payment.toLowerCase().contains('card')
                ? Icons.credit_card_rounded
                : Icons.payments_outlined,
            size: 13.5,
            color: AppConstants.posTextMedium,
          ),
          const SizedBox(width: 5),
          Text(
            payment,
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );

    final infoColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              orderNum,
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: isDineIn
                    ? const Color(0xFFEEF2FF)
                    : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                orderTypeLabel,
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: isDineIn
                      ? const Color(0xFF4338CA)
                      : AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          [
            if (tableName.isNotEmpty) tableName,
            if (customerName.isNotEmpty) customerName,
            '$itemsCount ${itemsCount == 1 ? 'item' : 'items'}',
            if (dateLabel.isNotEmpty) dateLabel,
          ].join(' • '),
          style: GoogleFonts.inter(
            fontSize: 12,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        if (syncError.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            syncError,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              color: AppConstants.posRed,
              fontWeight: FontWeight.w600,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ],
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _showOrderDetails(order),
        hoverColor: const Color(0xFFF8FAFC),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          child: isWide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: meta.bg,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: meta.fg.withValues(alpha: 0.22),
                        ),
                      ),
                      child: Icon(meta.icon, size: 18, color: meta.fg),
                    ),
                    const SizedBox(width: 14),
                    Expanded(child: infoColumn),
                    const SizedBox(width: 14),
                    SizedBox(
                      width: 104,
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: paymentBadge,
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 104,
                      child: Text(
                        formatCurrency(total),
                        textAlign: TextAlign.right,
                        style: GoogleFonts.inter(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                    const SizedBox(width: 18),
                    SizedBox(
                      width: statusColWidth,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Flexible(child: _SyncStatusChip(status: syncStatus)),
                          if (actionWidget != null) ...[
                            const SizedBox(width: 8),
                            actionWidget,
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: AppConstants.posTextLight,
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: meta.bg,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: meta.fg.withValues(alpha: 0.22),
                            ),
                          ),
                          child: Icon(meta.icon, size: 17, color: meta.fg),
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: infoColumn),
                        const SizedBox(width: 10),
                        Text(
                          formatCurrency(total),
                          style: GoogleFonts.inter(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        paymentBadge,
                        _SyncStatusChip(status: syncStatus),
                        ?actionWidget,
                      ],
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final showOosBanner =
        AppModeController.instance.outOfStockQueueCount.value > 0 ||
            _orders.any((o) =>
                (o['sync_status']?.toString() ?? '') == 'out_of_stock');

    return Container(
      color: AppConstants.posBackground,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildWholeHeaderCard(),
          const SizedBox(height: 14),
          if (showOosBanner)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFECACA)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(
                      Icons.inventory_2_outlined,
                      size: 17,
                      color: AppConstants.posRed,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Some orders could not synchronize due to Out of Stock products. Please open the affected order(s), remove unavailable products to recalculate totals, and click Sync Pending to retry.',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        height: 1.38,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF991B1B),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppConstants.posBorder),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.025),
                    blurRadius: 10,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: AppConstants.posGreen,
                      ),
                    )
                  : _orders.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 58,
                                  height: 58,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: const Icon(
                                    Icons.receipt_long_outlined,
                                    size: 28,
                                    color: AppConstants.posTextLight,
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  'No offline orders found',
                                  style: GoogleFonts.inter(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppConstants.posTextDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'No offline orders match the current filter.',
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    color: AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                if (_hasActiveFilters) ...[
                                  const SizedBox(height: 14),
                                  OutlinedButton.icon(
                                    onPressed: _clearFilters,
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: AppConstants.posGreenDark,
                                      side: const BorderSide(
                                        color: AppConstants.posGreenBorder,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.filter_alt_off_outlined,
                                      size: 16,
                                    ),
                                    label: const Text('Clear Filters'),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        )
                      : LayoutBuilder(
                          builder: (_, constraints) {
                            final isWide = constraints.maxWidth >= 860;
                            final double statusColWidth =
                                constraints.maxWidth >= 1060 ? 372.0 : 300.0;
                            return Column(
                              children: [
                                if (isWide) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 11,
                                    ),
                                    color: const Color(0xFFF8FAFC),
                                    child: Row(
                                      children: [
                                        const SizedBox(width: 52),
                                        Expanded(
                                          child: Text(
                                            'ORDER DETAILS',
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.5,
                                              color: AppConstants.posTextMedium,
                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ),
                                        const SizedBox(width: 14),
                                        SizedBox(
                                          width: 104,
                                          child: Text(
                                            'PAYMENT',
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.5,
                                              color: AppConstants.posTextMedium,
                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        SizedBox(
                                          width: 104,
                                          child: Text(
                                            'TOTAL',
                                            textAlign: TextAlign.right,
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.5,
                                              color: AppConstants.posTextMedium,
                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ),
                                        const SizedBox(width: 18),
                                        SizedBox(
                                          width: statusColWidth,
                                          child: Text(
                                            'STATUS & ACTION',
                                            textAlign: TextAlign.right,
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              letterSpacing: 0.5,
                                              color: AppConstants.posTextMedium,
                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ),
                                        const SizedBox(width: 24),
                                      ],
                                    ),
                                  ),
                                  const Divider(
                                    height: 1,
                                    color: AppConstants.posBorder,
                                  ),
                                ],
                                Expanded(
                                  child: ListView.separated(
                                    itemCount: _orders.length,
                                    separatorBuilder: (_, _) => const Divider(
                                      height: 1,
                                      color: AppConstants.posBorder,
                                    ),
                                    itemBuilder: (_, idx) => _buildOrderRow(
                                      _orders[idx],
                                      isWide: isWide,
                                      statusColWidth: statusColWidth,
                                    ),
                                  ),
                                ),
                                if (_total > 50) ...[
                                  const Divider(
                                    height: 1,
                                    color: AppConstants.posBorder,
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 18,
                                      vertical: 10,
                                    ),
                                    color: const Color(0xFFFBFCFD),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Text(
                                          'Page $_page • Showing ${_orders.length} of $_total orders',
                                          style: GoogleFonts.inter(
                                            fontSize: 12.5,
                                            color: AppConstants.posTextMedium,
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                        Row(
                                          children: [
                                            OutlinedButton(
                                              onPressed: _page > 1
                                                  ? () {
                                                      _page--;
                                                      _loadOrders();
                                                    }
                                                  : null,
                                              style: OutlinedButton.styleFrom(
                                                minimumSize: const Size(0, 34),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                ),
                                              ),
                                              child: const Text('Previous'),
                                            ),
                                            const SizedBox(width: 8),
                                            OutlinedButton(
                                              onPressed: _hasMore
                                                  ? () {
                                                      _page++;
                                                      _loadOrders();
                                                    }
                                                  : null,
                                              style: OutlinedButton.styleFrom(
                                                minimumSize: const Size(0, 34),
                                                shape: RoundedRectangleBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                ),
                                              ),
                                              child: const Text('Next'),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            );
                          },
                        ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SyncStatusChip extends StatelessWidget {
  final String status;

  const _SyncStatusChip({required this.status});

  @override
  Widget build(BuildContext context) {
    final meta = _statusMeta(status);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: meta.bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: meta.fg.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6.5,
            height: 6.5,
            decoration: BoxDecoration(
              color: meta.fg,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              meta.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: meta.fg,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }
}

class _OfflineOrderDetailsDialog extends StatefulWidget {
  final Map<String, dynamic> initialOrder;
  final Future<void> Function() onSaved;
  final Future<void> Function(Map<String, dynamic> updatedOrder) onRetrySingleOrder;

  const _OfflineOrderDetailsDialog({
    required this.initialOrder,
    required this.onSaved,
    required this.onRetrySingleOrder,
  });

  @override
  State<_OfflineOrderDetailsDialog> createState() =>
      _OfflineOrderDetailsDialogState();
}

class _OfflineOrderDetailsDialogState
    extends State<_OfflineOrderDetailsDialog> {
  late Map<String, dynamic> _order;
  late List<Map<String, dynamic>> _items;
  late List<StockValidationInsufficientItem> _insufficientItems;
  bool _hasEdits = false;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _order = Map<String, dynamic>.from(widget.initialOrder);
    _items = (_order['items'] as List?)
            ?.whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList() ??
        [];
    final rawIns = _order['insufficient_items'];
    _insufficientItems = rawIns is List
        ? rawIns
            .whereType<Map>()
            .map((e) => StockValidationInsufficientItem.fromJson(
                  Map<String, dynamic>.from(e),
                ))
            .toList()
        : const [];
  }

  StockValidationInsufficientItem? _matchInsufficient(
    Map<String, dynamic> item,
  ) {
    final pid = AppConstants.parseInt(item['product_id']);
    final vid = AppConstants.parseInt(item['variation_id']);
    for (final ins in _insufficientItems) {
      if (ins.productId == pid && (ins.variationId ?? 0) == vid) {
        return ins;
      }
    }
    return null;
  }

  bool _isOnlineBaseItem(Map<String, dynamic> item) {
    final srvId = AppConstants.parseInt(_order['server_order_id']);
    if (srvId <= 0) return false;
    final baseItems = _order['base_items'];
    if (baseItems is! List) return false;
    final pid = AppConstants.parseInt(item['product_id']);
    final vid = AppConstants.parseInt(item['variation_id']);
    return baseItems.whereType<Map>().any(
          (b) =>
              AppConstants.parseInt(b['product_id']) == pid &&
              AppConstants.parseInt(b['variation_id']) == vid,
        );
  }

  Future<void> _removeItemAt(int idx) async {
    if (_isBusy || idx < 0 || idx >= _items.length) return;
    final remaining = List<Map<String, dynamic>>.from(_items)..removeAt(idx);
    await _recalculateWithItems(remaining);
  }

  Future<void> _removeAllUnavailable() async {
    if (_isBusy) return;
    final remaining = _items.where((it) {
      if (_isOnlineBaseItem(it)) return true;
      return _matchInsufficient(it) == null;
    }).toList();
    if (remaining.length == _items.length) return;
    await _recalculateWithItems(remaining);
  }

  Future<void> _recalculateWithItems(
    List<Map<String, dynamic>> remaining,
  ) async {
    setState(() => _isBusy = true);
    try {
      final recalculated = await OrderService.recalculateOfflineOrder(
        order: _order,
        nextItems: remaining,
      );
      if (!mounted) return;
      final remainingKeys = remaining
          .map((it) =>
              '${AppConstants.parseInt(it['product_id'])}:${AppConstants.parseInt(it['variation_id'])}')
          .toSet();
      setState(() {
        _order = recalculated;
        _items = (recalculated['items'] as List?)
                ?.whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList() ??
            [];
        _insufficientItems = _insufficientItems
            .where((ins) => remainingKeys
                .contains('${ins.productId}:${ins.variationId ?? 0}'))
            .toList();
        _hasEdits = true;
        _isBusy = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _saveChanges({required bool retrySync}) async {
    final uuid = _order['client_order_uuid']?.toString() ?? '';
    if (uuid.isEmpty) return;
    setState(() => _isBusy = true);
    final bizId = await AuthService.instance.getBusinessId();
    if (_items.isEmpty) {
      await OrderSqlite.instance.clearOfflineOrderByUuid(
        uuid,
        businessId: bizId,
      );
      if (!mounted) return;
      Navigator.of(context).pop();
      await widget.onSaved();
      return;
    }

    await OrderSqlite.instance.updateOfflineOrderAfterItemRemoval(
      clientOrderUuid: uuid,
      updatedOrder: _order,
      businessId: bizId,
    );
    if (!mounted) return;
    Navigator.of(context).pop();
    if (retrySync) {
      await widget.onRetrySingleOrder(_order);
    } else {
      await widget.onSaved();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Order updated with recalculated totals. Click Sync Pending to retry synchronization.',
            ),
            backgroundColor: AppConstants.posGreen,
          ),
        );
      }
    }
  }

  Widget _buildMetaTile({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppConstants.posBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: AppConstants.posTextMedium),
          const SizedBox(width: 7),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.3,
                  color: AppConstants.posTextLight,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 1),
              Text(
                value,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTotalRow({
    required String label,
    required String value,
    Color? valueColor,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: AppConstants.posTextMedium,
              fontWeight: FontWeight.w500,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          Text(
            value,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: valueColor ?? AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final syncStatus = _order['sync_status']?.toString() ?? 'pending';
    final effectiveStatus = _hasEdits ? 'pending' : syncStatus;
    final headerMeta = _statusMeta(effectiveStatus);
    final isOutOfStock = syncStatus == 'out_of_stock';
    final isOmitted = syncStatus == 'omitted_order_closed' ||
        syncStatus == 'omitted_subterminal_modified' ||
        syncStatus == 'omitted_table_occupied';
    final omittedMap = _order['omitted_changes'] is Map
        ? Map<String, dynamic>.from(_order['omitted_changes'] as Map)
        : null;
    final addedList = (omittedMap?['added_items'] is List)
        ? (omittedMap!['added_items'] as List).whereType<Map>().toList()
        : const <Map>[];
    final subtotal = AppConstants.parseDouble(_order['subtotal']);
    final discAmt = AppConstants.parseDouble(_order['discount_amount']);
    final couponAmt = AppConstants.parseDouble(_order['coupon_discount_amount']);
    final taxAmt = AppConstants.parseDouble(_order['tax_amount']);
    final total = AppConstants.parseDouble(
      _order['payable_amount'] ?? _order['grand_total'] ?? _order['total_amount'],
    );
    final hasRemovableUnavailable =
        _items.any((it) => _matchInsufficient(it) != null && !_isOnlineBaseItem(it));
    final orderNum = _order['offline_order_number']?.toString() ??
        _order['order_number']?.toString() ??
        'Offline Order';
    final orderTypeLabel =
        _formatOrderTypeLabel(_order['order_type']?.toString() ?? 'QuickSale');
    final orderStatusLabel = _order['order_status']?.toString().trim() ?? '';
    final paymentLabel = _order['payment_method']?.toString().trim() ?? 'Cash';
    final tableName = _order['table_name']?.toString().trim() ?? '';
    final customerName = _order['customer_name']?.toString().trim() ?? '';
    final rawDate = _order['offline_created_at']?.toString() ??
        _order['created_at']?.toString() ??
        '';
    final dateLabel = _formatTimestamp(rawDate);
    final syncError = _order['sync_error']?.toString().trim() ?? '';
    final headerBorderColor = headerMeta.fg.withValues(alpha: 0.22);
    final maxHeight =
        (MediaQuery.sizeOf(context).height * 0.86).clamp(420.0, 760.0);

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 620, maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Tinted header banner
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 16),
              decoration: BoxDecoration(
                color: headerMeta.bg,
                border: Border(
                  bottom: BorderSide(color: headerBorderColor, width: 1),
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: headerBorderColor),
                    ),
                    child: Icon(
                      headerMeta.icon,
                      color: headerMeta.fg,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 10,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              orderNum,
                              style: GoogleFonts.inter(
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                                color: AppConstants.posTextDark,
                                letterSpacing: -0.2,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            _SyncStatusChip(status: effectiveStatus),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          dateLabel.isNotEmpty
                              ? 'Offline Order Details • $dateLabel'
                              : 'Offline Order Details',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppConstants.posTextMedium,
                            fontWeight: FontWeight.w500,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded, size: 20),
                    style: IconButton.styleFrom(
                      foregroundColor: AppConstants.posTextMedium,
                    ),
                    onPressed: _isBusy ? null : () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Scrollable body
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Order metadata summary card
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppConstants.posBorderMedium),
                      ),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _buildMetaTile(
                            icon: orderTypeLabel == 'Dine-In'
                                ? Icons.restaurant_rounded
                                : Icons.flash_on_rounded,
                            label: 'ORDER TYPE',
                            value: orderTypeLabel,
                          ),
                          if (orderStatusLabel.isNotEmpty)
                            _buildMetaTile(
                              icon: Icons.flag_outlined,
                              label: 'ORDER STATUS',
                              value: orderStatusLabel,
                            ),
                          _buildMetaTile(
                            icon: paymentLabel.toLowerCase().contains('card')
                                ? Icons.credit_card_rounded
                                : Icons.payments_outlined,
                            label: 'PAYMENT',
                            value: paymentLabel,
                          ),
                          if (tableName.isNotEmpty)
                            _buildMetaTile(
                              icon: Icons.table_restaurant_outlined,
                              label: 'TABLE',
                              value: tableName,
                            ),
                          if (customerName.isNotEmpty)
                            _buildMetaTile(
                              icon: Icons.person_outline_rounded,
                              label: 'CUSTOMER',
                              value: customerName,
                            ),
                        ],
                      ),
                    ),

                    if (isOutOfStock) ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color: _insufficientItems.isNotEmpty
                              ? const Color(0xFFFEF2F2)
                              : AppConstants.posGreenLight,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _insufficientItems.isNotEmpty
                                ? const Color(0xFFFECACA)
                                : AppConstants.posGreenBorder,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(
                                  _insufficientItems.isNotEmpty
                                      ? Icons.warning_amber_rounded
                                      : Icons.check_circle_outline_rounded,
                                  size: 19,
                                  color: _insufficientItems.isNotEmpty
                                      ? AppConstants.posRed
                                      : AppConstants.posGreenDark,
                                ),
                                const SizedBox(width: 9),
                                Expanded(
                                  child: Text(
                                    _insufficientItems.isNotEmpty
                                        ? 'Out of Stock – Please Update Order. Remove unavailable product(s) below to recalculate totals before retrying synchronization.'
                                        : 'Order updated! Click Save & Retry Sync to synchronize this order.',
                                    style: GoogleFonts.inter(
                                      fontSize: 12.5,
                                      height: 1.38,
                                      color: _insufficientItems.isNotEmpty
                                          ? AppConstants.posRed
                                          : AppConstants.posGreenDark,
                                      fontWeight: FontWeight.w600,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                              ],
                            ),
                            if (hasRemovableUnavailable) ...[
                              const SizedBox(height: 10),
                              Align(
                                alignment: Alignment.centerRight,
                                child: OutlinedButton.icon(
                                  onPressed:
                                      _isBusy ? null : _removeAllUnavailable,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppConstants.posRed,
                                    backgroundColor: Colors.white,
                                    side: const BorderSide(
                                      color: Color(0xFFFECACA),
                                    ),
                                    minimumSize: const Size(0, 34),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  icon: const Icon(
                                    Icons.delete_sweep_outlined,
                                    size: 16,
                                  ),
                                  label: const Text('Remove All Unavailable'),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ] else if (syncError.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF2F2),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFFECACA)),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(
                              Icons.error_outline_rounded,
                              size: 18,
                              color: AppConstants.posRed,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                syncError,
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  color: AppConstants.posRed,
                                  fontWeight: FontWeight.w600,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    if (isOmitted &&
                        (addedList.isNotEmpty || omittedMap != null)) ...[
                      const SizedBox(height: 14),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFBEB),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFFDE68A)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(
                                  Icons.sync_problem_rounded,
                                  size: 17,
                                  color: Color(0xFF92400E),
                                ),
                                const SizedBox(width: 7),
                                Text(
                                  'Omitted Changes (Primary POS)',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: const Color(0xFF92400E),
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ],
                            ),
                            if (addedList.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              for (final a in addedList)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 2),
                                  child: Text(
                                    '+ ${a['quantity'] ?? 1} x ${a['product_name'] ?? 'Item'} (${formatCurrency(AppConstants.parseDouble(a['price']))})',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                            ],
                            if ((omittedMap?['target_order_status']
                                        ?.toString() ??
                                    '')
                                .isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                'Offline Status: ${omittedMap!['target_order_status']} • Offline Total: ${formatCurrency(AppConstants.parseDouble(omittedMap['offline_grand_total']))}',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  color: AppConstants.posTextMedium,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 16),

                    // Items section card
                    Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppConstants.posBorderMedium),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: const BoxDecoration(
                              color: Color(0xFFF8FAFC),
                              border: Border(
                                bottom: BorderSide(
                                  color: AppConstants.posBorder,
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.shopping_bag_outlined,
                                  size: 16,
                                  color: AppConstants.posTextMedium,
                                ),
                                const SizedBox(width: 7),
                                Text(
                                  'Order Items',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: AppConstants.posTextDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: AppConstants.posBorderMedium,
                                    ),
                                  ),
                                  child: Text(
                                    '${_items.length}',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: AppConstants.posTextMedium,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (_items.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 24,
                              ),
                              child: Center(
                                child: Text(
                                  'No remaining products. Saving will remove this empty offline order.',
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    color: AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            )
                          else
                            for (int idx = 0; idx < _items.length; idx++) ...[
                              if (idx > 0)
                                const Divider(
                                  height: 1,
                                  color: AppConstants.posBorder,
                                ),
                              Builder(
                                builder: (_) {
                                  final it = _items[idx];
                                  final qty =
                                      AppConstants.parseInt(it['quantity'], 1);
                                  final price =
                                      AppConstants.parseDouble(it['price']);
                                  final ins = _matchInsufficient(it);
                                  final isBase = _isOnlineBaseItem(it);
                                  final canRemove = isOutOfStock && !isBase;
                                  final variationName =
                                      it['variation_name']?.toString().trim() ??
                                          '';
                                  final note = (it['notes'] ?? it['note'])
                                          ?.toString()
                                          .trim() ??
                                      '';

                                  return Container(
                                    color: ins != null
                                        ? const Color(0xFFFFF8F8)
                                        : Colors.transparent,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 11,
                                    ),
                                    child: Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        Container(
                                          constraints: const BoxConstraints(
                                            minWidth: 34,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: ins != null
                                                ? const Color(0xFFFEE2E2)
                                                : const Color(0xFFF1F5F9),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          alignment: Alignment.center,
                                          child: Text(
                                            '${qty}x',
                                            style: GoogleFonts.inter(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                              color: ins != null
                                                  ? AppConstants.posRed
                                                  : AppConstants.posTextDark,
                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ),
                                        const SizedBox(width: 11),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                it['product_name']?.toString() ??
                                                    'Product',
                                                style: GoogleFonts.inter(
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: ins != null
                                                      ? AppConstants.posRed
                                                      : AppConstants
                                                          .posTextDark,
                                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                              ),
                                              if (variationName.isNotEmpty ||
                                                  qty > 1) ...[
                                                const SizedBox(height: 2),
                                                Text(
                                                  [
                                                    if (variationName
                                                        .isNotEmpty)
                                                      variationName,
                                                    if (qty > 1)
                                                      '${formatCurrency(price)} each',
                                                  ].join(' • '),
                                                  style: GoogleFonts.inter(
                                                    fontSize: 11.5,
                                                    color: AppConstants
                                                        .posTextMedium,
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                              ],
                                              if (note.isNotEmpty) ...[
                                                const SizedBox(height: 4),
                                                ItemNoteChip(note: note),
                                              ],
                                              if (ins != null) ...[
                                                const SizedBox(height: 5),
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 8,
                                                    vertical: 3,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color:
                                                        const Color(0xFFFEE2E2),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      6,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    'Out of Stock (Req: ${ins.requestedStock}, Avail: ${ins.availableStock})',
                                                    style: GoogleFonts.inter(
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color:
                                                          AppConstants.posRed,
                                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                  ),
                                                ),
                                              ] else if (isBase) ...[
                                                const SizedBox(height: 3),
                                                Text(
                                                  'Already kitchened-in (Online Mode)',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: AppConstants
                                                        .posGreenDark,
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Text(
                                          formatCurrency(price * qty),
                                          style: GoogleFonts.inter(
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w800,
                                            color: AppConstants.posTextDark,
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                        if (canRemove) ...[
                                          const SizedBox(width: 4),
                                          IconButton(
                                            tooltip: 'Remove product',
                                            onPressed: _isBusy
                                                ? null
                                                : () => _removeItemAt(idx),
                                            icon: const Icon(
                                              Icons
                                                  .remove_circle_outline_rounded,
                                              color: AppConstants.posRed,
                                              size: 21,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ],
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Totals summary card
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppConstants.posBorderMedium),
                      ),
                      child: Column(
                        children: [
                          _buildTotalRow(
                            label: 'Subtotal',
                            value: formatCurrency(subtotal),
                          ),
                          if (discAmt > 0)
                            _buildTotalRow(
                              label: 'Discount',
                              value: '- ${formatCurrency(discAmt)}',
                              valueColor: AppConstants.posGreenDark,
                            ),
                          if (couponAmt > 0)
                            _buildTotalRow(
                              label: 'Coupon Discount',
                              value: '- ${formatCurrency(couponAmt)}',
                              valueColor: AppConstants.posGreenDark,
                            ),
                          if (taxAmt > 0)
                            _buildTotalRow(
                              label: 'Tax',
                              value: '+ ${formatCurrency(taxAmt)}',
                            ),
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: Divider(
                              height: 1,
                              color: AppConstants.posBorderMedium,
                            ),
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Total Amount',
                                style: GoogleFonts.inter(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              Text(
                                formatCurrency(total),
                                style: GoogleFonts.inter(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: AppConstants.posGreenDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Footer bar
            Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(
                  top: BorderSide(color: AppConstants.posBorder, width: 1),
                ),
              ),
              child: (isOutOfStock || _hasEdits)
                  ? Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        SizedBox(
                          height: 42,
                          child: OutlinedButton(
                            onPressed: (_isBusy ||
                                    (!_hasEdits &&
                                        _insufficientItems.isNotEmpty))
                                ? null
                                : () => _saveChanges(retrySync: false),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppConstants.posTextDark,
                              side: const BorderSide(
                                color: AppConstants.posBorderMedium,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                            ),
                            child: const Text('Save Order'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          height: 42,
                          child: ElevatedButton.icon(
                            onPressed: (_isBusy ||
                                    (!_hasEdits &&
                                        _insufficientItems.isNotEmpty))
                                ? null
                                : () => _saveChanges(retrySync: true),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppConstants.posGreen,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                            ),
                            icon: const Icon(Icons.sync_rounded, size: 17),
                            label: const Text('Save & Retry Sync'),
                          ),
                        ),
                      ],
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        SizedBox(
                          height: 42,
                          child: OutlinedButton(
                            onPressed: _isBusy
                                ? null
                                : () => Navigator.of(context).pop(),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppConstants.posTextDark,
                              side: const BorderSide(
                                color: AppConstants.posBorderMedium,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                            ),
                            child: const Text('Close'),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
