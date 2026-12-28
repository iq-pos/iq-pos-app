import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../data/order_sqlite.dart';
import '../models/floor_table_model.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/offline_sync_service.dart';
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
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    AppModeController.instance.pendingQueueCount.removeListener(_onQueueChanged);
    AppModeController.instance.omittedConflictCount.removeListener(_onQueueChanged);
    AppModeController.instance.failedQueueCount.removeListener(_onQueueChanged);
    super.dispose();
  }

  void _onQueueChanged() {
    if (mounted) _loadOrders();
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
    await showSwitchPosModeDialog(
      context,
      onOpenOfflineHistory: () {},
    );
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
          style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16),
        ),
        content: SizedBox(
          width: 360,
          height: 300,
          child: ListView.separated(
            itemCount: availableTables.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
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
                    style: GoogleFonts.inter(fontWeight: FontWeight.w700)),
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
        title: const Text('Discard Local Offline Order?'),
        content: Text(
          'Order ${order['offline_order_number'] ?? order['order_number']} will be permanently deleted from local offline storage.',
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
    final items = (order['items'] as List?)?.whereType<Map>().toList() ?? const [];
    final syncStatus = order['sync_status']?.toString() ?? 'pending';
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 620),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        order['offline_order_number']?.toString() ??
                            order['order_number']?.toString() ??
                            'Offline Order',
                        style: GoogleFonts.inter(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    _SyncStatusChip(status: syncStatus),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '${order['order_type']} • ${order['order_status']} • Payment: ${order['payment_method'] ?? 'Cash'}'
                  '${order['table_name'] != null ? ' • Table: ${order['table_name']}' : ''}',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: AppConstants.posTextMedium,
                  ),
                ),
                if ((order['sync_error']?.toString() ?? '').isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Text(
                      order['sync_error'].toString(),
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        color: AppConstants.posRed,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const Divider(height: 22),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const Divider(height: 12),
                    itemBuilder: (_, idx) {
                      final it = items[idx];
                      final qty = AppConstants.parseInt(it['quantity'], 1);
                      final price = AppConstants.parseDouble(it['price']);
                      final itemNote = normalizeItemNote(it['notes']?.toString());
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '$qty x ${it['product_name'] ?? 'Product'}',
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Text(
                                formatCurrency(price * qty),
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                          if (itemNote != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: ItemNoteChip(note: itemNote),
                            ),
                        ],
                      );
                    },
                  ),
                ),
                const Divider(height: 22),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Total Amount',
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      formatCurrency(
                        AppConstants.parseDouble(
                          order['grand_total'] ?? order['total_amount'],
                        ),
                      ),
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posGreenDark,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFF7FAF8),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.offline_pin_rounded,
                  color: AppConstants.posGreenDark, size: 26),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Offline Sales History',
                      style: GoogleFonts.inter(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ),
                    ),
                    Text(
                      'Locally stored Dine-In and Quick Sale orders awaiting or completed offline synchronization.',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        color: AppConstants.posTextMedium,
                      ),
                    ),
                  ],
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _loadOrders(resetPage: true),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Refresh'),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                onPressed: _syncNow,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.sync_rounded, size: 18),
                label: const Text('Sync Pending'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 240,
                child: TextField(
                  controller: _searchCtrl,
                  onSubmitted: (_) => _loadOrders(resetPage: true),
                  decoration: InputDecoration(
                    hintText: 'Search order #, table, customer...',
                    prefixIcon: const Icon(Icons.search_rounded, size: 18),
                    filled: true,
                    fillColor: Colors.white,
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppConstants.posBorder),
                    ),
                  ),
                ),
              ),
              for (final st in const [
                ('All', 'All'),
                ('pending', 'Pending'),
                ('failed', 'Failed'),
                ('omitted_table_occupied', 'Omitted – Table Occupied'),
                ('omitted_subterminal_modified', 'Omitted – Modified Online'),
                ('synced', 'Synced'),
              ])
                ChoiceChip(
                  label: Text(st.$2),
                  selected: _statusFilter == st.$1,
                  onSelected: (_) {
                    _statusFilter = st.$1;
                    _loadOrders(resetPage: true);
                  },
                ),
              DropdownButton<String>(
                value: _orderTypeFilter,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 'All', child: Text('All Types')),
                  DropdownMenuItem(value: 'QuickSale', child: Text('Quick Sale')),
                  DropdownMenuItem(value: 'DineIn', child: Text('Dine-In')),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  _orderTypeFilter = v;
                  _loadOrders(resetPage: true);
                },
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _orders.isEmpty
                    ? Center(
                        child: Text(
                          'No offline orders match the current filter.',
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            color: AppConstants.posTextMedium,
                          ),
                        ),
                      )
                    : Card(
                        elevation: 0,
                        color: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                          side: const BorderSide(color: AppConstants.posBorder),
                        ),
                        child: ListView.separated(
                          padding: const EdgeInsets.all(12),
                          itemCount: _orders.length,
                          separatorBuilder: (_, __) => const Divider(height: 1),
                          itemBuilder: (_, idx) {
                            final order = _orders[idx];
                            final orderNum = order['offline_order_number']?.toString() ??
                                order['order_number']?.toString() ??
                                'ORD-OFF';
                            final syncStatus =
                                order['sync_status']?.toString() ?? 'pending';
                            final orderType =
                                order['order_type']?.toString() ?? 'QuickSale';
                            final total = AppConstants.parseDouble(
                              order['grand_total'] ?? order['total_amount'],
                            );
                            final itemsCount = (order['items'] as List?)?.length ?? 0;
                            final rawDate =
                                order['offline_created_at']?.toString() ??
                                order['created_at']?.toString() ??
                                '';
                            final localDate = DateTime.tryParse(rawDate)?.toLocal();
                            final dateLabel = localDate != null
                                ? '${localDate.year}-${localDate.month.toString().padLeft(2, '0')}-${localDate.day.toString().padLeft(2, '0')} '
                                    '${localDate.hour.toString().padLeft(2, '0')}:${localDate.minute.toString().padLeft(2, '0')}'
                                : rawDate;

                            return InkWell(
                              onTap: () => _showOrderDetails(order),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      flex: 3,
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            orderNum,
                                            style: GoogleFonts.inter(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w800,
                                              color: AppConstants.posTextDark,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '$orderType'
                                            '${order['table_name'] != null ? ' • ${order['table_name']}' : ''}'
                                            ' • $itemsCount item(s) • $dateLabel',
                                            style: GoogleFonts.inter(
                                              fontSize: 12,
                                              color: AppConstants.posTextMedium,
                                            ),
                                          ),
                                          if ((order['sync_error']?.toString() ?? '')
                                              .isNotEmpty) ...[
                                            const SizedBox(height: 3),
                                            Text(
                                              order['sync_error'].toString(),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: GoogleFonts.inter(
                                                fontSize: 11.5,
                                                color: AppConstants.posRed,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Text(
                                      order['payment_method']?.toString() ?? 'Cash',
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(width: 18),
                                    Text(
                                      formatCurrency(total),
                                      style: GoogleFonts.inter(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                        color: AppConstants.posTextDark,
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    _SyncStatusChip(status: syncStatus),
                                    if (syncStatus == 'omitted_table_occupied' ||
                                        syncStatus == 'omitted_subterminal_modified') ...[
                                      const SizedBox(width: 8),
                                      if (syncStatus == 'omitted_table_occupied')
                                        TextButton(
                                          onPressed: () =>
                                              _reassignOmittedTable(order),
                                          child: const Text('Reassign Table'),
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
                                    ] else if (syncStatus == 'failed') ...[
                                      const SizedBox(width: 8),
                                      TextButton(
                                        onPressed: () => _retryFailedSingle(order),
                                        child: const Text('Retry'),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
          ),
          if (_total > 50) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  'Page $_page (${_orders.length} of $_total)',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: AppConstants.posTextMedium,
                  ),
                ),
                const SizedBox(width: 12),
                OutlinedButton(
                  onPressed: _page > 1
                      ? () {
                          _page--;
                          _loadOrders();
                        }
                      : null,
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
                  child: const Text('Next'),
                ),
              ],
            ),
          ],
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
    final s = status.toLowerCase();
    Color bg = const Color(0xFFFFF7ED);
    Color fg = const Color(0xFFB45309);
    String label = 'Pending';
    if (s == 'syncing') {
      bg = const Color(0xFFEFF6FF);
      fg = const Color(0xFF1D4ED8);
      label = 'Syncing';
    } else if (s == 'failed') {
      bg = const Color(0xFFFEF2F2);
      fg = AppConstants.posRed;
      label = 'Failed';
    } else if (s == 'omitted_table_occupied') {
      bg = const Color(0xFFFFFBEB);
      fg = const Color(0xFF92400E);
      label = 'Omitted – Table Occupied';
    } else if (s == 'omitted_subterminal_modified') {
      bg = const Color(0xFFFFFBEB);
      fg = const Color(0xFF92400E);
      label = 'Omitted – Modified Online';
    } else if (s == 'synced') {
      bg = AppConstants.posGreenLight;
      fg = AppConstants.posGreenDark;
      label = 'Synced';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.25)),
      ),
      child: Text(
        label,
        style: GoogleFonts.inter(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }
}
