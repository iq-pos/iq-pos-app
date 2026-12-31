import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/business_module_config.dart';
import '../services/auth_service.dart';
import '../services/business_module_service.dart';
import '../services/delivery_service.dart';
import '../services/location_service.dart';
import '../services/settings_service.dart';
import '../utils/api_error_helper.dart';
import '../widgets/delivery_dialogs.dart';
import '../widgets/delivery_route_map_dialog.dart';
import '../widgets/smart_order_qr_dialog.dart';
import '../widgets/smooth_sliding_toggle.dart';
import 'delivery_detail_screen.dart';

enum _DeliveryQrChoice { customerDelivery, deliveryPartner }

class DeliveryScreen extends StatefulWidget {
  final VoidCallback? onMenuToggle;

  const DeliveryScreen({super.key, this.onMenuToggle});

  @override
  State<DeliveryScreen> createState() => _DeliveryScreenState();
}

class _DeliveryScreenState extends State<DeliveryScreen> {
  static const String _noInternetMessage = 'Unable to connect to the internet';

  static const List<String> _filterStatuses = [
    'All',
    'Pending',
    'Accepted',
    'Started',
    'OutForDelivery',
  ];

  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _pollTimer;

  bool _loading = true;
  bool _actionBusy = false;
  String? _error;
  String _statusFilter = 'All';
  List<Map<String, dynamic>> _orders = [];

  /// Tracks order IDs whose item dropdown is expanded (collapsed by default).
  final Set<int> _expandedOrderIds = {};

  /// When non-null, renders `DeliveryDetailScreen` inline inside the right-hand
  /// content area so the left sidebar stays visible and interactive.
  Map<String, dynamic>? _viewingOrder;

  @override
  void initState() {
    super.initState();
    _loadOrders();
    // HTTP periodic refresh every 15s (zero Socket.IO usage per specification)
    _pollTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && !_actionBusy) {
        _loadOrders(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  String _formatDeliveryError(Object error) {
    if (ApiErrorHelper.isOfflineException(error)) {
      return _noInternetMessage;
    }
    final raw = error.toString().replaceFirst('Exception: ', '');
    if (raw.toLowerCase().contains('socketfailed') ||
        ApiErrorHelper.isOfflineMessage(raw)) {
      return _noInternetMessage;
    }
    return raw;
  }

  Future<void> _loadOrders({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final list = await DeliveryService.instance.fetchDeliveryOrders(
        search: _searchCtrl.text,
      );
      if (!mounted) return;
      setState(() {
        _orders = list;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (!silent) {
          _error = _formatDeliveryError(e);
        }
      });
    }
  }

  Future<void> _showDeliveryQrDialog() async {
    final choice = await _showDeliveryQrSelectionDialog();
    if (choice == null || !mounted) return;

    final bizId = await SettingsService.resolveCurrentBusinessId();
    final locId = LocationService.instance.currentLocationId ??
        await AuthService.instance.getLocationId();
    final baseUrl = await SettingsService.instance.getSmartOrderingBaseUrl();
    if (!mounted) return;

    if (choice == _DeliveryQrChoice.customerDelivery) {
      final deliveryUrl = SettingsService.buildSmartOrderingUrl(
        baseUrl: baseUrl,
        mode: 'delivery=',
        businessId: bizId,
        locationId: locId,
      );

      SmartOrderQrDialog.show(
        context: context,
        title: 'Food Delivery · Smart Ordering QR',
        subtitle: 'Scan to open the Food Delivery ordering website',
        fetchQr: () => SettingsService.instance.getSmartOrderQR(mode: 'delivery', businessId: bizId),
        defaultUrl: deliveryUrl,
        forcedUrl: deliveryUrl,
        placardTitle: 'FOOD DELIVERY',
        placardSubtitle: 'Scan with your phone camera to order delivery',
        placardType: 'SMART ORDERING DELIVERY PLACARD',
        fileNamePrefix: 'food-delivery-qr',
        infoText: 'Customers can scan this QR code to open the Food Delivery storefront directly for this branch.',
        requireSmartOrderingModule: false,
      );
      return;
    }

    if (bizId.trim().isEmpty || locId == null || locId <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a business location before generating the Delivery Partner QR.'),
          backgroundColor: AppConstants.posRed,
        ),
      );
      return;
    }

    final partnerUrl = SettingsService.buildDeliveryPartnerUrl(
      baseUrl: baseUrl,
      businessId: bizId,
      locationId: locId,
    );

    SmartOrderQrDialog.show(
      context: context,
      title: 'Delivery Partner · Website QR',
      subtitle: 'Scan to open the Delivery Partner login portal',
      fetchQr: () async => null,
      defaultUrl: partnerUrl,
      forcedUrl: partnerUrl,
      placardTitle: 'DELIVERY PARTNER',
      placardSubtitle: 'Scan with your phone camera to open the rider portal',
      placardType: 'DELIVERY PARTNER PORTAL PLACARD',
      fileNamePrefix: 'delivery-partner-qr',
      infoText: 'Delivery partners can scan this QR code to open the rider portal for this branch.',
      requireSmartOrderingModule: false,
    );
  }

  Future<_DeliveryQrChoice?> _showDeliveryQrSelectionDialog() {
    Widget optionTile({
      required BuildContext ctx,
      required Key key,
      required _DeliveryQrChoice choice,
      required IconData icon,
      required String title,
      required String subtitle,
      required Color accentColor,
      required Color bgColor,
    }) {
      return InkWell(
        key: key,
        onTap: () => Navigator.pop(ctx, choice),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: accentColor.withValues(alpha: 0.3)),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: accentColor, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: AppConstants.posTextMedium,
                        height: 1.3,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.chevron_right_rounded, color: accentColor, size: 20),
            ],
          ),
        ),
      );
    }

    return showDialog<_DeliveryQrChoice>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        titlePadding: const EdgeInsets.fromLTRB(20, 18, 14, 0),
        contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
        actionsPadding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppConstants.posGreenLight,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.qr_code_2_rounded,
                size: 22,
                color: AppConstants.posGreenDark,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Print QR',
                    style: GoogleFonts.inter(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Select which delivery QR code to display and print',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded, size: 20, color: AppConstants.posTextMedium),
              onPressed: () => Navigator.pop(ctx),
              splashRadius: 18,
            ),
          ],
        ),
        content: SizedBox(
          width: 390,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              optionTile(
                ctx: ctx,
                key: const Key('delivery_qr_option_customer'),
                choice: _DeliveryQrChoice.customerDelivery,
                icon: Icons.storefront_rounded,
                title: 'Customer Delivery',
                subtitle: 'Smart Ordering website for customers to place delivery orders',
                accentColor: AppConstants.posGreenDark,
                bgColor: AppConstants.posGreenLight,
              ),
              const SizedBox(height: 10),
              optionTile(
                ctx: ctx,
                key: const Key('delivery_qr_option_partner'),
                choice: _DeliveryQrChoice.deliveryPartner,
                icon: Icons.two_wheeler_rounded,
                title: 'Delivery Partner',
                subtitle: 'Delivery Partner portal login for riders at this location',
                accentColor: const Color(0xFF1D4ED8),
                bgColor: const Color(0xFFEFF6FF),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Cancel',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> get _filteredOrders {
    if (_statusFilter == 'All') return _orders;
    return _orders
        .where((o) => (o['delivery_status']?.toString() ?? 'Pending') == _statusFilter)
        .toList();
  }

  int _countForFilter(String st) {
    if (st == 'All') return _orders.length;
    return _orders
        .where((o) => (o['delivery_status']?.toString() ?? 'Pending') == st)
        .length;
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? AppConstants.posRed : AppConstants.posGreenDark,
      ),
    );
  }

  void _openViewScreen(Map<String, dynamic> summaryOrder) {
    setState(() {
      _viewingOrder = Map<String, dynamic>.from(summaryOrder);
    });
  }

  Future<void> _openAssignPartnerDialog(Map<String, dynamic> ord) async {
    final orderId = AppConstants.parseInt(ord['id']);
    List<Map<String, dynamic>> partners = [];
    try {
      partners = await DeliveryService.instance.fetchDeliveryPartners(status: 'Active');
    } catch (e) {
      _showSnack(_formatDeliveryError(e), isError: true);
      return;
    }
    if (!mounted) return;

    final selectedPartnerId = await showDeliveryPartnerDialog(
      context: context,
      order: ord,
      partners: partners,
    );
    if (selectedPartnerId == null) return;

    setState(() => _actionBusy = true);
    try {
      await DeliveryService.instance.assignDeliveryPartner(
        orderId: orderId,
        partnerId: selectedPartnerId,
      );
      _showSnack('Delivery partner assigned successfully.');
      await _loadOrders(silent: true);
    } catch (e) {
      _showSnack(_formatDeliveryError(e), isError: true);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _openUpdateStatusDialog(Map<String, dynamic> ord) async {
    final orderId = AppConstants.parseInt(ord['id']);
    if (ord['delivery_partner_id'] == null) {
      _showSnack('Please assign a delivery partner before updating delivery status.', isError: true);
      await _openAssignPartnerDialog(ord);
      return;
    }

    final currentStatus = ord['delivery_status']?.toString() ?? 'Pending';
    final currentIdx = DeliveryUiHelper.orderedStatuses.indexOf(currentStatus);
    final nextChoices = DeliveryUiHelper.orderedStatuses
        .where((st) => DeliveryUiHelper.orderedStatuses.indexOf(st) > currentIdx)
        .toList();

    if (nextChoices.isEmpty) {
      _showSnack('Order has no remaining delivery status steps.');
      return;
    }

    final chosen = await showDeliveryStatusDialog(
      context: context,
      order: ord,
      nextChoices: nextChoices,
    );
    if (chosen == null) return;

    setState(() => _actionBusy = true);
    try {
      await DeliveryService.instance.updateDeliveryStatus(
        orderId: orderId,
        deliveryStatus: chosen,
      );
      _showSnack(
        chosen == 'Completed'
            ? 'Order marked Completed and recorded in Sales History.'
            : 'Order status updated to ${DeliveryUiHelper.statusLabel(chosen)}.',
      );
      await _loadOrders(silent: true);
    } catch (e) {
      _showSnack(_formatDeliveryError(e), isError: true);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _confirmCancel(Map<String, dynamic> ord) async {
    final orderId = AppConstants.parseInt(ord['id']);
    final ok = await showDeliveryConfirmActionDialog(
      context: context,
      order: ord,
      isDelete: false,
    );
    if (!ok) return;

    setState(() => _actionBusy = true);
    try {
      await DeliveryService.instance.updateDeliveryStatus(
        orderId: orderId,
        deliveryStatus: 'Cancelled',
      );
      _showSnack('Delivery order cancelled.');
      await _loadOrders(silent: true);
    } catch (e) {
      _showSnack(_formatDeliveryError(e), isError: true);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _confirmDelete(Map<String, dynamic> ord) async {
    final orderId = AppConstants.parseInt(ord['id']);
    final ok = await showDeliveryConfirmActionDialog(
      context: context,
      order: ord,
      isDelete: true,
    );
    if (!ok) return;

    setState(() => _actionBusy = true);
    try {
      await DeliveryService.instance.deleteDeliveryOrder(orderId);
      _showSnack('Delivery order deleted.');
      await _loadOrders(silent: true);
    } catch (e) {
      _showSnack(_formatDeliveryError(e), isError: true);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Widget _buildStatusSegmentedBar() {
    final toggleItems = _filterStatuses.map((st) {
      final label = st == 'All' ? 'All Active' : DeliveryUiHelper.statusLabel(st);
      final icon = st == 'All' ? Icons.grid_view_rounded : DeliveryUiHelper.statusIcon(st);
      return SmoothToggleItem<String>(
        value: st,
        label: label,
        icon: icon,
        count: _countForFilter(st),
      );
    }).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final needsScroll = constraints.maxWidth < 740;
        final toggle = SmoothSlidingToggle<String>(
          items: toggleItems,
          selectedValue: _statusFilter,
          height: 48,
          itemWidth: needsScroll ? 156 : null,
          padding: const EdgeInsets.all(4),
          backgroundColor: const Color(0xFFE2E8F0).withValues(alpha: 0.7),
          indicatorColor: Colors.white,
          activeTextColor: const Color(0xFF0F172A),
          inactiveTextColor: const Color(0xFF475569),
          activeIconColor: AppConstants.posGreenDark,
          inactiveIconColor: const Color(0xFF64748B),
          border: Border.all(color: const Color(0xFFCBD5E1).withValues(alpha: 0.8)),
          borderRadius: BorderRadius.circular(14),
          indicatorBorderRadius: BorderRadius.circular(10),
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeInOutCubic,
          onValueChanged: (val) {
            if (_statusFilter != val) {
              setState(() => _statusFilter = val);
            }
          },
        );

        if (needsScroll) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: toggle,
          );
        }
        return toggle;
      },
    );
  }

  Widget _buildMetaTile({
    required IconData icon,
    required String label,
    required String value,
    Color? iconColor,
    Color? bgColor,
    Color? borderColor,
    Color? valueColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bgColor ?? const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: borderColor ?? const Color(0xFFE2E8F0)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: iconColor ?? const Color(0xFF64748B)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF64748B),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: valueColor ?? const Color(0xFF0F172A),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderCard(Map<String, dynamic> ord) {
    final orderId = AppConstants.parseInt(ord['id']);
    final status = ord['delivery_status']?.toString() ?? 'Pending';
    final partnerName = ord['partner_name']?.toString().trim();
    final partnerPhone = ord['partner_phone']?.toString().trim();
    final hasPartner =
        ord['delivery_partner_id'] != null && partnerName != null && partnerName.isNotEmpty;
    final items = DeliveryUiHelper.extractItems(ord);
    final totalQty = items.fold<int>(0, (s, it) => s + AppConstants.parseInt(it['quantity'], 1));
    final isExpanded = _expandedOrderIds.contains(orderId);
    final customerName = ord['customer_name']?.toString().trim().isNotEmpty == true
        ? ord['customer_name'].toString().trim()
        : 'Customer';
    final customerPhone = ord['customer_phone']?.toString().trim();

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Row: Order #, Status, Timestamp, Payment Badge & Grand Total
            Row(
              children: [
                Text(
                  '#${ord['order_number'] ?? ord['id']}',
                  style: GoogleFonts.inter(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF0F172A),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(width: 10),
                DeliveryUiHelper.buildStatusBadge(status),
                const SizedBox(width: 8),
                DeliveryUiHelper.buildPaymentBadge(
                  ord['payment_method']?.toString() ?? 'Cash',
                  ord['payment_status']?.toString() ?? 'Pending',
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    DeliveryUiHelper.formatDateTime(ord['created_at']),
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: const Color(0xFF64748B),
                      fontWeight: FontWeight.w500,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  '${AppConstants.currencySymbol}${AppConstants.parseDouble(ord['grand_total']).toStringAsFixed(2)}',
                  style: GoogleFonts.inter(
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                    color: AppConstants.posGreenDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Customer / Address / Delivery Partner Metadata Row
            LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 700;
                final custTile = _buildMetaTile(
                  icon: Icons.person_outline_rounded,
                  label: 'Customer',
                  value: customerPhone != null && customerPhone.isNotEmpty
                      ? '$customerName · $customerPhone'
                      : customerName,
                );
                final addrTile = _buildMetaTile(
                  icon: Icons.location_on_outlined,
                  label: 'Delivery Address',
                  value: ord['delivery_address']?.toString().trim().isNotEmpty == true
                      ? ord['delivery_address'].toString().trim()
                      : '—',
                );
                final partnerTile = _buildMetaTile(
                  icon: Icons.delivery_dining_rounded,
                  label: 'Delivery Partner',
                  value: hasPartner
                      ? '$partnerName${partnerPhone != null && partnerPhone.isNotEmpty ? ' ($partnerPhone)' : ''}'
                      : 'Unassigned',
                  iconColor: hasPartner ? AppConstants.posGreenDark : const Color(0xFFD97706),
                  bgColor: hasPartner ? const Color(0xFFECFDF5) : const Color(0xFFFFFBEB),
                  borderColor: hasPartner ? const Color(0xFFA7F3D0) : const Color(0xFFFDE68A),
                  valueColor: hasPartner ? const Color(0xFF065F46) : const Color(0xFF92400E),
                );

                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 3, child: custTile),
                      const SizedBox(width: 10),
                      Expanded(flex: 4, child: addrTile),
                      const SizedBox(width: 10),
                      Expanded(flex: 3, child: partnerTile),
                    ],
                  );
                }
                return Column(
                  children: [
                    custTile,
                    const SizedBox(height: 8),
                    addrTile,
                    const SizedBox(height: 8),
                    partnerTile,
                  ],
                );
              },
            ),

            // Expandable Delivery Items Dropdown (products visible only when expanded)
            if (items.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isExpanded
                        ? AppConstants.posGreenBorder
                        : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: ValueKey('delivery_items_dropdown_$orderId'),
                        onTap: () {
                          setState(() {
                            if (isExpanded) {
                              _expandedOrderIds.remove(orderId);
                            } else {
                              _expandedOrderIds.add(orderId);
                            }
                          });
                        },
                        borderRadius: BorderRadius.vertical(
                          top: const Radius.circular(11),
                          bottom: Radius.circular(isExpanded ? 0 : 11),
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: isExpanded ? AppConstants.posGreenLight : const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.vertical(
                              top: const Radius.circular(11),
                              bottom: Radius.circular(isExpanded ? 0 : 11),
                            ),
                            border: isExpanded
                                ? const Border(bottom: BorderSide(color: AppConstants.posGreenBorder))
                                : null,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.shopping_bag_outlined,
                                size: 15.5,
                                color: isExpanded
                                    ? AppConstants.posGreenDark
                                    : const Color(0xFF475569),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Delivery Items (${items.length} ${items.length == 1 ? 'item' : 'items'} · $totalQty qty)',
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: isExpanded
                                        ? AppConstants.posGreenDark
                                        : const Color(0xFF334155),
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                              if (AppConstants.parseDouble(ord['delivery_fee']) > 0) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(color: const Color(0xFFE2E8F0)),
                                  ),
                                  child: Text(
                                    'Fee ${AppConstants.currencySymbol}${AppConstants.parseDouble(ord['delivery_fee']).toStringAsFixed(2)}',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: const Color(0xFF475569),
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: isExpanded
                                        ? AppConstants.posGreenBorder
                                        : const Color(0xFFCBD5E1),
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      isExpanded ? 'Hide Products' : 'View Products',
                                      style: GoogleFonts.inter(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        color: isExpanded
                                            ? AppConstants.posGreenDark
                                            : const Color(0xFF334155),
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                    const SizedBox(width: 4),
                                    AnimatedRotation(
                                      turns: isExpanded ? 0.5 : 0.0,
                                      duration: const Duration(milliseconds: 220),
                                      curve: Curves.easeInOut,
                                      child: Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                        size: 18,
                                        color: isExpanded
                                            ? AppConstants.posGreenDark
                                            : const Color(0xFF334155),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 240),
                      curve: Curves.easeInOut,
                      clipBehavior: Clip.hardEdge,
                      child: isExpanded
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                for (var i = 0; i < items.length; i++) ...[
                                  DeliveryUiHelper.buildDeliveryItemTile(items[i], compact: true),
                                  if (i < items.length - 1)
                                    const Divider(height: 1, color: Color(0xFFE2E8F0)),
                                ],
                              ],
                            )
                          : const SizedBox(width: double.infinity, height: 0),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 12),
            const Divider(height: 1, color: Color(0xFFE2E8F0)),
            const SizedBox(height: 12),

            // Footer Action Buttons
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _openViewScreen(ord),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    side: const BorderSide(color: Color(0xFFCBD5E1)),
                  ),
                  icon: const Icon(Icons.visibility_outlined, size: 16),
                  label: Text('View', style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                ),
                ValueListenableBuilder<BusinessModuleConfig>(
                  valueListenable: BusinessModuleService.instance.configNotifier,
                  builder: (context, cfg, _) {
                    if (!cfg.isLocationMapEnabled) {
                      return const SizedBox.shrink();
                    }
                    return OutlinedButton.icon(
                      onPressed: () => DeliveryRouteMapDialog.show(context, order: ord),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF1D4ED8),
                        backgroundColor: const Color(0xFFEFF6FF),
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        side: const BorderSide(color: Color(0xFFBFDBFE)),
                      ),
                      icon: const Icon(Icons.route_rounded, size: 16),
                      label: Text('View Location', style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                    );
                  },
                ),
                OutlinedButton.icon(
                  onPressed: _actionBusy ? null : () => _openAssignPartnerDialog(ord),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    side: const BorderSide(color: Color(0xFFCBD5E1)),
                  ),
                  icon: const Icon(Icons.person_pin_circle_outlined, size: 16),
                  label: Text(
                    hasPartner ? 'Change Partner' : 'Assign Partner',
                    style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: _actionBusy ? null : () => _openUpdateStatusDialog(ord),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppConstants.posGreenDark,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(
                    hasPartner
                        ? (status == 'Pending' ? 'Start Order / Update Status' : 'Update Status')
                        : 'Update Status',
                    style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFD97706),
                    side: const BorderSide(color: Color(0xFFFCD34D)),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _actionBusy ? null : () => _confirmCancel(ord),
                  icon: const Icon(Icons.cancel_outlined, size: 16),
                  label: Text('Cancel', style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppConstants.posRed,
                    side: const BorderSide(color: Color(0xFFFECACA)),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _actionBusy ? null : () => _confirmDelete(ord),
                  icon: const Icon(Icons.delete_outline_rounded, size: 16),
                  label: Text('Delete', style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_viewingOrder != null) {
      return DeliveryDetailScreen(
        key: ValueKey<int>(AppConstants.parseInt(_viewingOrder!['id'])),
        initialOrder: _viewingOrder!,
        embedded: true,
        onBack: (didMutate) {
          setState(() => _viewingOrder = null);
          if (didMutate) {
            _loadOrders(silent: true);
          }
        },
      );
    }

    final visible = _filteredOrders;

    return Container(
      color: AppConstants.posBackground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Full-width Top Header Bar (zero left gap)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 780;
                final titleGroup = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AppConstants.posGreenLight,
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(color: AppConstants.posGreenBorder),
                      ),
                      child: const Icon(
                        Icons.delivery_dining_rounded,
                        size: 24,
                        color: AppConstants.posGreenDark,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Food Delivery Orders',
                            style: GoogleFonts.inter(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFF0F172A),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          Text(
                            'Active unscheduled branch delivery orders · Completed orders move to Sales History',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              color: const Color(0xFF64748B),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                  ],
                );

                final searchField = SizedBox(
                  width: isCompact ? double.infinity : 270,
                  height: 42,
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (_) => setState(() {}),
                    onSubmitted: (_) => _loadOrders(),
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: Colors.black,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    cursorColor: Colors.black,
                    textAlignVertical: TextAlignVertical.center,
                    decoration: InputDecoration(
                      hintText: 'Search order #, customer, phone...',
                      hintStyle: GoogleFonts.inter(
                        fontSize: 13,
                        color: const Color(0xFF64748B),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        size: 19,
                        color: Color(0xFF475569),
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 38,
                        minHeight: 38,
                      ),
                      isDense: true,
                      filled: true,
                      fillColor: const Color(0xFFF8FAFC),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(
                          color: AppConstants.posGreenDark,
                          width: 1.4,
                        ),
                      ),
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(
                                Icons.clear_rounded,
                                size: 17,
                                color: Color(0xFF475569),
                              ),
                              onPressed: () {
                                _searchCtrl.clear();
                                _loadOrders();
                              },
                            )
                          : null,
                    ),
                  ),
                );

                final refreshButton = ElevatedButton.icon(
                  onPressed: _loading ? null : () => _loadOrders(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppConstants.posGreenDark,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text('Refresh', style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                );

                final printQrButton = OutlinedButton.icon(
                  key: const Key('delivery_print_qr_btn'),
                  onPressed: _showDeliveryQrDialog,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppConstants.posGreenDark,
                    backgroundColor: AppConstants.posGreenLight,
                    side: const BorderSide(color: AppConstants.posGreenBorder),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.qr_code_2_rounded, size: 18),
                  label: Text('Print QR', style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                );

                if (isCompact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(child: titleGroup),
                          const SizedBox(width: 10),
                          refreshButton,
                          const SizedBox(width: 8),
                          printQrButton,
                        ],
                      ),
                      const SizedBox(height: 12),
                      searchField,
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: titleGroup),
                    const SizedBox(width: 14),
                    searchField,
                    const SizedBox(width: 10),
                    refreshButton,
                    const SizedBox(width: 8),
                    printQrButton,
                  ],
                );
              },
            ),
          ),

          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Smooth Sliding Status Toggle Bar
                  _buildStatusSegmentedBar(),
                  const SizedBox(height: 16),

                  // Main Content Area with Smooth Transition Between Status Filters
                  Expanded(
                    child: _loading
                        ? const Center(child: CircularProgressIndicator())
                        : _error != null
                            ? Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      _error!,
                                      style: GoogleFonts.inter(
                                        color: AppConstants.posRed,
                                        fontWeight: FontWeight.w600,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                    const SizedBox(height: 12),
                                    ElevatedButton(
                                      onPressed: () => _loadOrders(),
                                      child: const Text('Retry'),
                                    ),
                                  ],
                                ),
                              )
                            : AnimatedSwitcher(
                                duration: const Duration(milliseconds: 220),
                                switchInCurve: Curves.easeOutCubic,
                                switchOutCurve: Curves.easeInCubic,
                                child: visible.isEmpty
                                    ? Center(
                                        key: ValueKey<String>('empty-$_statusFilter'),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Container(
                                              width: 72,
                                              height: 72,
                                              decoration: BoxDecoration(
                                                color: Colors.white,
                                                shape: BoxShape.circle,
                                                border: Border.all(color: const Color(0xFFE2E8F0)),
                                              ),
                                              child: Icon(
                                                Icons.delivery_dining_outlined,
                                                size: 38,
                                                color: Colors.grey.shade400,
                                              ),
                                            ),
                                            const SizedBox(height: 12),
                                            Text(
                                              _statusFilter == 'All'
                                                  ? 'No active delivery orders'
                                                  : 'No ${DeliveryUiHelper.statusLabel(_statusFilter).toLowerCase()} delivery orders',
                                              style: GoogleFonts.inter(
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: const Color(0xFF334155),
                                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              'New customer delivery orders appear here automatically.',
                                              style: GoogleFonts.inter(
                                                fontSize: 13,
                                                color: const Color(0xFF64748B),
                                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                            ),
                                          ],
                                        ),
                                      )
                                    : ListView.separated(
                                        key: ValueKey<String>('list-$_statusFilter'),
                                        itemCount: visible.length,
                                        separatorBuilder: (_, _) => const SizedBox(height: 14),
                                        itemBuilder: (context, idx) => _buildOrderCard(visible[idx]),
                                      ),
                              ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
