import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../services/app_mode_controller.dart';
import '../services/delivery_service.dart';
import 'google_map_webview.dart';

/// Embedded Google Map monitoring dialog opened from `Delivery -> Food Delivery -> View Location`.
/// Shows Restaurant marker, Customer marker, driving route polyline, distance, and ETA.
class DeliveryRouteMapDialog extends StatefulWidget {
  final int orderId;
  final String orderNumber;
  final String? customerName;
  final String? deliveryAddress;

  const DeliveryRouteMapDialog({
    super.key,
    required this.orderId,
    required this.orderNumber,
    this.customerName,
    this.deliveryAddress,
  });

  static Future<void> show(
    BuildContext context, {
    required Map<String, dynamic> order,
  }) {
    return showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (_) => DeliveryRouteMapDialog(
        orderId: AppConstants.parseInt(order['id']),
        orderNumber: order['order_number']?.toString() ?? '#${order['id']}',
        customerName: order['customer_name']?.toString(),
        deliveryAddress: order['delivery_address']?.toString(),
      ),
    );
  }

  @override
  State<DeliveryRouteMapDialog> createState() => _DeliveryRouteMapDialogState();
}

class _DeliveryRouteMapDialogState extends State<DeliveryRouteMapDialog> {
  bool _loading = true;
  String? _errorCode;
  String? _errorMessage;
  Map<String, dynamic>? _routeData;

  @override
  void initState() {
    super.initState();
    _loadRoute();
  }

  Future<void> _loadRoute({bool refresh = false}) async {
    if (AppModeController.instance.isOfflineMode) {
      setState(() {
        _loading = false;
        _errorCode = 'OFFLINE';
        _errorMessage =
            'The POS is currently offline. Please switch to Online Mode to view the delivery route.';
      });
      return;
    }

    setState(() {
      _loading = true;
      _errorCode = null;
      _errorMessage = null;
    });

    try {
      final res = await DeliveryService.instance.fetchDeliveryOrderRoute(
        widget.orderId,
        refresh: refresh,
      );
      if (!mounted) return;
      if (res['success'] == true) {
        setState(() {
          _routeData = res;
          _loading = false;
        });
      } else {
        setState(() {
          _loading = false;
          _errorCode = res['code']?.toString();
          _errorMessage =
              res['message']?.toString() ?? 'Unable to load driving route.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  String _viewerUrl(Map<String, dynamic> data) {
    final base = AppConstants.baseUrl.endsWith('/')
        ? AppConstants.baseUrl.substring(0, AppConstants.baseUrl.length - 1)
        : AppConstants.baseUrl;
    final origin = data['origin'] as Map?;
    final dest = data['destination'] as Map?;
    return Uri.parse('$base/maps/route-viewer').replace(
      queryParameters: {
        'oLat': '${origin?['latitude'] ?? ''}',
        'oLng': '${origin?['longitude'] ?? ''}',
        'dLat': '${dest?['latitude'] ?? ''}',
        'dLng': '${dest?['longitude'] ?? ''}',
        'polyline': '${data['polyline'] ?? ''}',
        'restaurantLabel': '${origin?['label'] ?? 'Restaurant'}',
        'customerLabel': '${dest?['label'] ?? 'Customer'}',
      },
    ).toString();
  }

  Widget _statChip({
    required IconData icon,
    required String label,
    required String value,
    required Color bg,
    required Color fg,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: fg.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 17, color: fg),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              Text(
                value,
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: fg,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final data = _routeData;
    final distanceText = data?['distance_text']?.toString() ?? '—';
    final etaText = data?['duration_text']?.toString() ?? '—';

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: (size.width * 0.88).clamp(320.0, 960.0),
        height: (size.height * 0.86).clamp(440.0, 720.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 14),
              decoration: const BoxDecoration(
                color: Color(0xFFEFF6FF),
                border: Border(
                  bottom: BorderSide(color: Color(0xFFBFDBFE)),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: const Icon(
                      Icons.route_rounded,
                      color: Color(0xFF1D4ED8),
                      size: 21,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Delivery Route — ${widget.orderNumber}',
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          [
                            if ((widget.customerName ?? '').isNotEmpty)
                              widget.customerName!,
                            if ((widget.deliveryAddress ?? '').isNotEmpty)
                              widget.deliveryAddress!,
                          ].join(' • '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh route',
                    onPressed: _loading ? null : () => _loadRoute(refresh: true),
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),

            // Distance & ETA summary strip
            if (data != null)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: const BoxDecoration(
                  color: Color(0xFFF8FAFC),
                  border: Border(
                    bottom: BorderSide(color: AppConstants.posBorder),
                  ),
                ),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _statChip(
                      icon: Icons.straighten_rounded,
                      label: 'Driving Distance',
                      value: distanceText,
                      bg: const Color(0xFFEFF6FF),
                      fg: const Color(0xFF1D4ED8),
                    ),
                    _statChip(
                      icon: Icons.schedule_rounded,
                      label: 'Estimated Travel Time (ETA)',
                      value: etaText,
                      bg: AppConstants.posGreenLight,
                      fg: AppConstants.posGreenDark,
                    ),
                  ],
                ),
              ),

            // Body
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: AppConstants.posGreen,
                      ),
                    )
                  : _errorMessage != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _errorCode == 'MISSING_BUSINESS_LOCATION' ||
                                          _errorCode ==
                                              'MISSING_CUSTOMER_LOCATION'
                                      ? Icons.location_off_rounded
                                      : Icons.error_outline_rounded,
                                  size: 46,
                                  color: AppConstants.posOrange,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  _errorMessage!,
                                  textAlign: TextAlign.center,
                                  style: GoogleFonts.inter(
                                    fontSize: 14,
                                    color: AppConstants.posTextDark,
                                    fontWeight: FontWeight.w600,
                                    height: 1.45,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(height: 16),
                                OutlinedButton.icon(
                                  onPressed: () => _loadRoute(refresh: true),
                                  icon: const Icon(Icons.refresh_rounded, size: 17),
                                  label: const Text('Retry'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : GoogleMapWebView(url: _viewerUrl(data!)),
            ),
          ],
        ),
      ),
    );
  }
}
