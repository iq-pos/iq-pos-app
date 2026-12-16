import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../services/delivery_service.dart';
import '../utils/geo_helper.dart';
import '../widgets/delivery_dialogs.dart';
import '../widgets/embedded_google_map.dart';

/// Full two-column Delivery Details screen opened when clicking "View"
/// on a delivery order card.
/// - Left Column: Delivery information, customer details, delivery address,
///   delivery partner, and delivery status progression.
/// - Right Column: Cart items, product customization details, pricing,
///   and complete amount breakdown.
class DeliveryDetailScreen extends StatefulWidget {
  final Map<String, dynamic> initialOrder;

  /// When `true`, renders cleanly inside `MainScreen`'s right-hand content pane
  /// instead of pushing a full-screen route that covers the left sidebar.
  final bool embedded;
  final ValueChanged<bool>? onBack;

  @visibleForTesting
  final Widget Function(
    double? restaurantLat,
    double? restaurantLng,
    double? customerLat,
    double? customerLng,
  )? mapBuilder;

  const DeliveryDetailScreen({
    super.key,
    required this.initialOrder,
    this.embedded = false,
    this.onBack,
    this.mapBuilder,
  });

  @override
  State<DeliveryDetailScreen> createState() => _DeliveryDetailScreenState();
}

class _DeliveryDetailScreenState extends State<DeliveryDetailScreen> {
  late Map<String, dynamic> _order;
  bool _loading = false;
  bool _actionBusy = false;
  bool _didMutate = false;
  bool _showLocationMap = false;

  int get _orderId => AppConstants.parseInt(_order['id']);

  @override
  void initState() {
    super.initState();
    _order = Map<String, dynamic>.from(widget.initialOrder);
    _refreshDetail();
  }

  Future<void> _refreshDetail({bool showLoader = false}) async {
    if (_orderId <= 0) return;
    if (showLoader) setState(() => _loading = true);
    try {
      final fresh = await DeliveryService.instance.fetchDeliveryOrderById(_orderId);
      if (!mounted) return;
      setState(() {
        _order = fresh;
        _loading = false;
      });
    } catch (_) {
      if (mounted && showLoader) setState(() => _loading = false);
    }
  }

  void _closeDetail([bool? mutated]) {
    final result = mutated ?? _didMutate;
    if (widget.embedded || widget.onBack != null) {
      widget.onBack?.call(result);
    } else if (mounted) {
      Navigator.pop(context, result);
    }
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

  Future<void> _handleAssignPartner() async {
    List<Map<String, dynamic>> partners = [];
    try {
      partners = await DeliveryService.instance.fetchDeliveryPartners(status: 'Active');
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Exception: ', ''), isError: true);
      return;
    }
    if (!mounted) return;

    final selectedId = await showDeliveryPartnerDialog(
      context: context,
      order: _order,
      partners: partners,
    );
    if (selectedId == null) return;

    setState(() => _actionBusy = true);
    try {
      final updated = await DeliveryService.instance.assignDeliveryPartner(
        orderId: _orderId,
        partnerId: selectedId,
      );
      if (!mounted) return;
      setState(() {
        _order = updated;
        _didMutate = true;
      });
      _showSnack('Delivery partner assigned successfully.');
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _handleUpdateStatus() async {
    if (_order['delivery_partner_id'] == null) {
      _showSnack('Please assign a delivery partner before updating delivery status.', isError: true);
      await _handleAssignPartner();
      return;
    }

    final currentStatus = _order['delivery_status']?.toString() ?? 'Pending';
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
      order: _order,
      nextChoices: nextChoices,
    );
    if (chosen == null) return;

    setState(() => _actionBusy = true);
    try {
      final updated = await DeliveryService.instance.updateDeliveryStatus(
        orderId: _orderId,
        deliveryStatus: chosen,
      );
      if (!mounted) return;
      _didMutate = true;
      if (chosen == 'Completed') {
        _showSnack('Order marked Completed and recorded in Sales History.');
        _closeDetail(true);
        return;
      }
      setState(() => _order = updated);
      _showSnack('Order status updated to ${DeliveryUiHelper.statusLabel(chosen)}.');
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _handleCancelOrder() async {
    final ok = await showDeliveryConfirmActionDialog(
      context: context,
      order: _order,
      isDelete: false,
    );
    if (!ok) return;

    setState(() => _actionBusy = true);
    try {
      await DeliveryService.instance.updateDeliveryStatus(
        orderId: _orderId,
        deliveryStatus: 'Cancelled',
      );
      if (!mounted) return;
      _didMutate = true;
      _showSnack('Delivery order cancelled.');
      _closeDetail(true);
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _handleDeleteOrder() async {
    final ok = await showDeliveryConfirmActionDialog(
      context: context,
      order: _order,
      isDelete: true,
    );
    if (!ok) return;

    setState(() => _actionBusy = true);
    try {
      await DeliveryService.instance.deleteDeliveryOrder(_orderId);
      if (!mounted) return;
      _didMutate = true;
      _showSnack('Delivery order deleted.');
      _closeDetail(true);
    } catch (e) {
      _showSnack(e.toString().replaceFirst('Exception: ', ''), isError: true);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Widget _sectionCard({
    required String title,
    required IconData icon,
    required Widget child,
    Widget? trailing,
  }) {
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Row(
              children: [
                Icon(icon, size: 19, color: AppConstants.posGreenDark),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    title,
                    style: GoogleFonts.inter(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF0F172A),
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(18),
            child: child,
          ),
        ],
      ),
    );
  }

  Widget _infoLine(IconData icon, String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: const Color(0xFF64748B)),
          const SizedBox(width: 8),
          SizedBox(
            width: 118,
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF64748B),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: valueColor ?? const Color(0xFF0F172A),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusTimelineCard(String currentStatus) {
    final stages = DeliveryUiHelper.orderedStatuses;
    final currentIdx = stages.indexOf(currentStatus);

    String? timestampFor(String stage) {
      switch (stage) {
        case 'Pending':
          return DeliveryUiHelper.formatDateTime(_order['created_at']);
        case 'Accepted':
          return _order['accepted_at'] != null ? DeliveryUiHelper.formatDateTime(_order['accepted_at']) : null;
        case 'Started':
          return _order['started_at'] != null ? DeliveryUiHelper.formatDateTime(_order['started_at']) : null;
        case 'OutForDelivery':
          return _order['out_for_delivery_at'] != null
              ? DeliveryUiHelper.formatDateTime(_order['out_for_delivery_at'])
              : null;
        case 'Completed':
          return _order['completed_at'] != null ? DeliveryUiHelper.formatDateTime(_order['completed_at']) : null;
        default:
          return null;
      }
    }

    return _sectionCard(
      title: 'Delivery Status & Timeline',
      icon: Icons.timeline_rounded,
      trailing: DeliveryUiHelper.buildStatusBadge(currentStatus),
      child: Column(
        children: [
          for (var i = 0; i < stages.length; i++) ...[
            Builder(
              builder: (_) {
                final st = stages[i];
                final isCompleted = currentIdx > i || currentStatus == 'Completed';
                final isActive = currentIdx == i && currentStatus != 'Completed';
                final ts = timestampFor(st);
                final dotColor = isCompleted
                    ? AppConstants.posGreenDark
                    : (isActive ? const Color(0xFFF59E0B) : const Color(0xFFCBD5E1));

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Column(
                      children: [
                        Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: isCompleted
                                ? AppConstants.posGreenDark
                                : (isActive ? const Color(0xFFFEF3C7) : Colors.white),
                            shape: BoxShape.circle,
                            border: Border.all(color: dotColor, width: 2),
                          ),
                          alignment: Alignment.center,
                          child: isCompleted
                              ? const Icon(Icons.check_rounded, size: 14, color: Colors.white)
                              : Text(
                                  '${i + 1}',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: isActive ? const Color(0xFFB45309) : const Color(0xFF94A3B8),
                                  ),
                                ),
                        ),
                        if (i < stages.length - 1)
                          Container(
                            width: 2,
                            height: 26,
                            color: isCompleted ? AppConstants.posGreenDark : const Color(0xFFE2E8F0),
                          ),
                      ],
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  DeliveryUiHelper.statusLabel(st),
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: (isCompleted || isActive) ? FontWeight.w700 : FontWeight.w600,
                                    color: (isCompleted || isActive)
                                        ? const Color(0xFF0F172A)
                                        : const Color(0xFF94A3B8),
                                  ),
                                ),
                                const Spacer(),
                                if (ts != null)
                                  Text(
                                    ts,
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      color: const Color(0xFF64748B),
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                              ],
                            ),
                            Text(
                              DeliveryUiHelper.statusDescription(st),
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: const Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLeftColumn(String status, bool hasPartner) {
    final custName = _order['customer_name']?.toString().trim() ?? 'Customer';
    final custPhone = _order['customer_phone']?.toString().trim() ?? '—';
    final custEmail = _order['customer_email']?.toString().trim() ?? '';
    final address = _order['delivery_address']?.toString().trim() ?? '—';
    final notes = _order['notes']?.toString().trim() ?? '';
    final partnerName = _order['partner_name']?.toString().trim() ?? '';
    final partnerPhone = _order['partner_phone']?.toString().trim() ?? '';
    final initial = custName.isNotEmpty ? custName[0].toUpperCase() : 'C';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Delivery Information Card
        _sectionCard(
          title: 'Delivery Information',
          icon: Icons.receipt_long_rounded,
          child: Column(
            children: [
              _infoLine(Icons.tag_rounded, 'Order Number', '#${_order['order_number'] ?? _order['id']}'),
              _infoLine(Icons.schedule_rounded, 'Placed On', DeliveryUiHelper.formatDateTime(_order['created_at'])),
              _infoLine(
                Icons.payments_outlined,
                'Payment',
                '${_order['payment_method'] ?? 'Cash'} · ${_order['payment_status'] ?? 'Pending'}',
              ),
              if (notes.isNotEmpty)
                _infoLine(Icons.sticky_note_2_outlined, 'Order Note', notes, valueColor: const Color(0xFF92400E)),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Customer Details & Delivery Address Card
        _sectionCard(
          title: 'Customer & Delivery Address',
          icon: Icons.person_outline_rounded,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 20,
                    backgroundColor: AppConstants.posGreenLight,
                    child: Text(
                      initial,
                      style: GoogleFonts.inter(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                        color: AppConstants.posGreenDark,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          custName,
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          custEmail.isNotEmpty ? '$custPhone · $custEmail' : custPhone,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: const Color(0xFF64748B),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(13),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.location_on_rounded, size: 18, color: AppConstants.posGreenDark),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Delivery Address',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF64748B),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            address,
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF0F172A),
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Delivery Partner Card
        _sectionCard(
          title: 'Delivery Partner',
          icon: Icons.delivery_dining_rounded,
          trailing: TextButton.icon(
            onPressed: _actionBusy ? null : _handleAssignPartner,
            icon: const Icon(Icons.edit_outlined, size: 16),
            label: Text(hasPartner ? 'Change Partner' : 'Assign Partner'),
          ),
          child: hasPartner
              ? Container(
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 19,
                        backgroundColor: AppConstants.posGreenDark,
                        child: Text(
                          partnerName.isNotEmpty ? partnerName[0].toUpperCase() : 'R',
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              partnerName,
                              style: GoogleFonts.inter(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: const Color(0xFF065F46),
                              ),
                            ),
                            if (partnerPhone.isNotEmpty)
                              Text(
                                partnerPhone,
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: const Color(0xFF047857),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              : Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded, color: Color(0xFFD97706)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'No delivery partner assigned yet. Assign a rider to advance order status.',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF92400E),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 16),

        // Delivery Status Timeline
        _buildStatusTimelineCard(status),
      ],
    );
  }

  Widget _buildRightColumn() {
    final items = DeliveryUiHelper.extractItems(_order);
    final totalQty = items.fold<int>(0, (s, it) => s + AppConstants.parseInt(it['quantity'], 1));
    final subtotal = AppConstants.parseDouble(_order['subtotal']);
    final discount = AppConstants.parseDouble(_order['discount_amount']);
    final taxAmount = AppConstants.parseDouble(_order['tax_amount']);
    final taxPct = AppConstants.parseDouble(_order['tax_percentage']);
    final deliveryFee = AppConstants.parseDouble(_order['delivery_fee']);
    final roundOff = AppConstants.parseDouble(_order['round_off_amount']);
    final grandTotal = AppConstants.parseDouble(_order['grand_total']);
    final rawTaxBreakdown = _order['tax_breakdown'] is List ? (_order['tax_breakdown'] as List) : const [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Cart Items Card
        _sectionCard(
          title: 'Cart Details (${items.length} ${items.length == 1 ? 'Item' : 'Items'} · $totalQty Qty)',
          icon: Icons.shopping_bag_outlined,
          child: items.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: Text(
                      'No line items found for this delivery order.',
                      style: GoogleFonts.inter(fontSize: 13, color: const Color(0xFF64748B)),
                    ),
                  ),
                )
              : Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    children: [
                      for (var i = 0; i < items.length; i++) ...[
                        DeliveryUiHelper.buildDeliveryItemTile(items[i]),
                        if (i < items.length - 1)
                          const Divider(height: 1, color: Color(0xFFE2E8F0)),
                      ],
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 16),

        // Complete Amount Breakdown Card
        _sectionCard(
          title: 'Amount Breakdown',
          icon: Icons.calculate_outlined,
          trailing: DeliveryUiHelper.buildPaymentBadge(
            _order['payment_method']?.toString() ?? 'Cash',
            _order['payment_status']?.toString() ?? 'Pending',
          ),
          child: Column(
            children: [
              _breakdownRow('Items Subtotal', subtotal),
              if (discount > 0)
                _breakdownRow('Discount', discount, prefix: '- ', valueColor: AppConstants.posRed),
              if (rawTaxBreakdown.isNotEmpty)
                ...rawTaxBreakdown.whereType<Map>().map((t) {
                  final tName = t['name']?.toString() ?? 'Tax';
                  final tPct = AppConstants.parseDouble(t['percentage']);
                  final tAmt = AppConstants.parseDouble(t['tax_amount']);
                  final lbl = tPct > 0 ? '$tName (${tPct.toStringAsFixed(tPct.truncateToDouble() == tPct ? 0 : 2)}%)' : tName;
                  return _breakdownRow(lbl, tAmt, prefix: '+ ');
                })
              else if (taxAmount > 0)
                _breakdownRow(
                  taxPct > 0
                      ? 'Tax (${taxPct.toStringAsFixed(taxPct.truncateToDouble() == taxPct ? 0 : 2)}%)'
                      : 'Tax',
                  taxAmount,
                  prefix: '+ ',
                ),
              _breakdownRow(
                'Delivery Fee',
                deliveryFee,
                prefix: deliveryFee > 0 ? '+ ' : '',
                overrideText: deliveryFee <= 0 ? 'Free' : null,
                valueColor: deliveryFee <= 0 ? AppConstants.posGreenDark : null,
              ),
              if (roundOff.abs() > 0.0001)
                _breakdownRow(
                  'Round Off',
                  roundOff.abs(),
                  prefix: roundOff > 0 ? '+ ' : '- ',
                  valueColor: roundOff > 0 ? AppConstants.posGreenDark : AppConstants.posRed,
                ),
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Divider(height: 1, color: Color(0xFFE2E8F0)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFA7F3D0)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Grand Total',
                      style: GoogleFonts.inter(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF065F46),
                      ),
                    ),
                    Text(
                      '${AppConstants.currencySymbol}${grandTotal.toStringAsFixed(2)}',
                      style: GoogleFonts.inter(
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                        color: AppConstants.posGreenDark,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _breakdownRow(
    String label,
    double amount, {
    String prefix = '',
    String? overrideText,
    Color? valueColor,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              color: const Color(0xFF475569),
            ),
          ),
          Text(
            overrideText ?? '$prefix${AppConstants.currencySymbol}${amount.toStringAsFixed(2)}',
            style: GoogleFonts.inter(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: valueColor ?? const Color(0xFF0F172A),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailTopBar(String status, bool hasPartner, bool isTerminal) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              OutlinedButton.icon(
                onPressed: () => _closeDetail(),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0F172A),
                  side: const BorderSide(color: Color(0xFFE2E8F0)),
                  backgroundColor: const Color(0xFFF8FAFC),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.arrow_back_rounded, size: 18, color: Color(0xFF0F172A)),
                label: Text(
                  'Back',
                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: () => setState(() => _showLocationMap = !_showLocationMap),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _showLocationMap ? Colors.white : AppConstants.posGreenDark,
                  backgroundColor: _showLocationMap ? AppConstants.posGreenDark : const Color(0xFFECFDF5),
                  side: const BorderSide(color: AppConstants.posGreenDark),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: Icon(
                  _showLocationMap ? Icons.map_rounded : Icons.location_on_rounded,
                  size: 17,
                ),
                label: Text(
                  _showLocationMap ? 'Hide Location' : 'View Location',
                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'Delivery #${_order['order_number'] ?? _order['id']}',
                style: GoogleFonts.inter(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(width: 10),
              DeliveryUiHelper.buildStatusBadge(status),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                onPressed: _loading ? null : () => _refreshDetail(showLoader: true),
                icon: const Icon(Icons.refresh_rounded, color: AppConstants.posGreenDark),
                tooltip: 'Refresh Details',
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFFF8FAFC),
                  side: const BorderSide(color: Color(0xFFE2E8F0)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              if (!isTerminal) ...[
                OutlinedButton.icon(
                  onPressed: _actionBusy ? null : _handleAssignPartner,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF0F172A),
                    side: const BorderSide(color: Color(0xFFCBD5E1)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.person_pin_circle_outlined, size: 17, color: Color(0xFF0F172A)),
                  label: Text(
                    hasPartner ? 'Change Partner' : 'Assign Partner',
                    style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppConstants.posGreenDark,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _actionBusy ? null : _handleUpdateStatus,
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(
                    hasPartner
                        ? (status == 'Pending' ? 'Start Order / Update Status' : 'Update Status')
                        : 'Update Status',
                    style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFD97706),
                    side: const BorderSide(color: Color(0xFFFCD34D)),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _actionBusy ? null : _handleCancelOrder,
                  icon: const Icon(Icons.cancel_outlined, size: 17),
                  label: Text('Cancel', style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 13)),
                ),
                IconButton(
                  onPressed: _actionBusy ? null : _handleDeleteOrder,
                  icon: const Icon(Icons.delete_outline_rounded, color: AppConstants.posRed),
                  tooltip: 'Delete Order',
                  style: IconButton.styleFrom(
                    side: const BorderSide(color: Color(0xFFFECACA)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLocationMapPanel() {
    final restLat = GeoHelper.parseNullableCoord(_order['restaurant_latitude']);
    final restLng = GeoHelper.parseNullableCoord(_order['restaurant_longitude']);
    final custLat = GeoHelper.parseNullableCoord(_order['customer_latitude']);
    final custLng = GeoHelper.parseNullableCoord(_order['customer_longitude']);

    final hasRest = GeoHelper.isValidLatLng(restLat, restLng);
    final hasCust = GeoHelper.isValidLatLng(custLat, custLng);

    final restaurantName = _order['restaurant_name']?.toString().trim().isNotEmpty == true
        ? _order['restaurant_name'].toString().trim()
        : 'Restaurant Location';
    final customerName = _order['customer_name']?.toString().trim().isNotEmpty == true
        ? _order['customer_name'].toString().trim()
        : 'Customer Location';

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: const BoxDecoration(
              color: Color(0xFFF8FAFC),
              borderRadius: BorderRadius.vertical(top: Radius.circular(15)),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Row(
              children: [
                const Icon(Icons.map_rounded, size: 20, color: AppConstants.posGreenDark),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Restaurant & Customer Location Map',
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF0F172A),
                        ),
                      ),
                      Text(
                        'Order #${_order['order_number'] ?? _order['id']}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => setState(() => _showLocationMap = false),
                  icon: const Icon(Icons.close_rounded, color: Color(0xFF64748B)),
                  tooltip: 'Close Map',
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                _coordBadge(
                  label: 'Restaurant',
                  available: hasRest,
                  text: hasRest
                      ? GeoHelper.formatLatLng(restLat!, restLng!)
                      : 'Location not saved',
                  dotColor: const Color(0xFF16A34A),
                ),
                _coordBadge(
                  label: 'Customer',
                  available: hasCust,
                  text: hasCust
                      ? GeoHelper.formatLatLng(custLat!, custLng!)
                      : 'Location not saved',
                  dotColor: const Color(0xFFDC2626),
                ),
              ],
            ),
          ),
          if (!hasRest && !hasCust)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.location_off_rounded,
                        size: 46,
                        color: Color(0xFF94A3B8),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Location Coordinates Unavailable',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Neither the restaurant business location nor the customer delivery location has saved coordinates yet.',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          color: const Color(0xFF64748B),
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            )
          else ...[
            if (!hasRest || !hasCust)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline_rounded, size: 17, color: Color(0xFFD97706)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          !hasRest
                              ? 'Restaurant coordinates are not saved in Account Settings yet. Showing customer marker only.'
                              : 'Customer coordinates were not saved for this order. Showing restaurant marker only.',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF92400E),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: widget.mapBuilder != null
                        ? widget.mapBuilder!(
                            hasRest ? restLat : null,
                            hasRest ? restLng : null,
                            hasCust ? custLat : null,
                            hasCust ? custLng : null,
                          )
                        : EmbeddedGoogleMap(
                            mode: EmbeddedMapMode.dualMarkers,
                            restaurantLatitude: hasRest ? restLat : null,
                            restaurantLongitude: hasRest ? restLng : null,
                            restaurantTitle: restaurantName,
                            customerLatitude: hasCust ? custLat : null,
                            customerLongitude: hasCust ? custLng : null,
                            customerTitle: customerName,
                          ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _coordBadge({
    required String label,
    required bool available,
    required String text,
    required Color dotColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: available ? const Color(0xFFF8FAFC) : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: available ? const Color(0xFFE2E8F0) : const Color(0xFFFDE68A),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: available ? dotColor : const Color(0xFFD97706),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$label: $text',
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: available ? const Color(0xFF0F172A) : const Color(0xFF92400E),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailBody(String status, bool hasPartner) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        if (_showLocationMap) {
          if (constraints.maxWidth >= 900) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 5,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 20, 0, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildLeftColumn(status, hasPartner),
                        const SizedBox(height: 16),
                        _buildRightColumn(),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  flex: 6,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(0, 20, 20, 20),
                    child: _buildLocationMapPanel(),
                  ),
                ),
              ],
            );
          }

          return SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: 440, child: _buildLocationMapPanel()),
                const SizedBox(height: 16),
                _buildLeftColumn(status, hasPartner),
                const SizedBox(height: 16),
                _buildRightColumn(),
              ],
            ),
          );
        }

        final twoColumn = constraints.maxWidth >= 820;
        return SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1440),
              child: twoColumn
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 5,
                          child: _buildLeftColumn(status, hasPartner),
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          flex: 6,
                          child: _buildRightColumn(),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _buildLeftColumn(status, hasPartner),
                        const SizedBox(height: 16),
                        _buildRightColumn(),
                      ],
                    ),
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = _order['delivery_status']?.toString() ?? 'Pending';
    final partnerName = _order['partner_name']?.toString().trim();
    final hasPartner =
        _order['delivery_partner_id'] != null && partnerName != null && partnerName.isNotEmpty;
    final isTerminal = status == 'Completed' || status == 'Cancelled';

    if (widget.embedded) {
      return Container(
        color: AppConstants.posBackground,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildDetailTopBar(status, hasPartner, isTerminal),
            Expanded(child: _buildDetailBody(status, hasPartner)),
          ],
        ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _closeDetail();
        }
      },
      child: Scaffold(
        backgroundColor: AppConstants.posBackground,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildDetailTopBar(status, hasPartner, isTerminal),
              Expanded(child: _buildDetailBody(status, hasPartner)),
            ],
          ),
        ),
      ),
    );
  }
}
