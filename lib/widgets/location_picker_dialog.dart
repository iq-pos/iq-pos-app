import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/location_model.dart';
import '../services/app_mode_controller.dart';
import '../services/location_service.dart';
import 'google_map_webview.dart';

/// Embedded Google Map picker dialog opened from `Account -> Add Location`.
/// Saves selected coordinates strictly against `(business_id, location_id)`.
class BusinessLocationPickerDialog extends StatefulWidget {
  final LocationModel location;

  const BusinessLocationPickerDialog({
    super.key,
    required this.location,
  });

  static Future<LocationModel?> show(
    BuildContext context, {
    required LocationModel location,
  }) {
    return showDialog<LocationModel>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.5),
      builder: (_) => BusinessLocationPickerDialog(location: location),
    );
  }

  @override
  State<BusinessLocationPickerDialog> createState() =>
      _BusinessLocationPickerDialogState();
}

class _BusinessLocationPickerDialogState
    extends State<BusinessLocationPickerDialog> {
  bool _saving = false;
  String? _errorText;

  String _pickerUrl() {
    final base = AppConstants.baseUrl.endsWith('/')
        ? AppConstants.baseUrl.substring(0, AppConstants.baseUrl.length - 1)
        : AppConstants.baseUrl;
    final qp = <String, String>{
      'mode': 'business',
      if (widget.location.hasCoordinates) ...{
        'lat': widget.location.latitude!.toString(),
        'lng': widget.location.longitude!.toString(),
      },
    };
    return Uri.parse('$base/maps/picker')
        .replace(queryParameters: qp)
        .toString();
  }

  Future<void> _handleMessage(Map<String, dynamic> msg) async {
    final type = msg['type']?.toString() ?? '';
    if (type == 'cancel') {
      if (mounted && !_saving) Navigator.of(context).pop();
      return;
    }
    if (type != 'location_selected' || _saving) return;

    final lat = (msg['latitude'] as num?)?.toDouble();
    final lng = (msg['longitude'] as num?)?.toDouble();
    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
      setState(() => _errorText = 'Invalid coordinates returned from map.');
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });

    final result = await LocationService.instance.updateLocationCoordinates(
      locationId: widget.location.id,
      latitude: lat,
      longitude: lng,
      placeId: msg['place_id']?.toString(),
      formattedAddress: msg['formatted_address']?.toString(),
    );

    if (!mounted) return;
    if (result.success && result.location != null) {
      Navigator.of(context).pop(result.location);
    } else {
      setState(() {
        _saving = false;
        _errorText = result.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isOffline = AppModeController.instance.isOfflineMode;

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      insetPadding: const EdgeInsets.all(20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      clipBehavior: Clip.antiAlias,
      child: SizedBox(
        width: (size.width * 0.88).clamp(320.0, 920.0),
        height: (size.height * 0.84).clamp(420.0, 680.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 14),
              decoration: const BoxDecoration(
                color: AppConstants.posGreenLight,
                border: Border(
                  bottom: BorderSide(color: AppConstants.posGreenBorder),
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
                      border: Border.all(color: AppConstants.posGreenBorder),
                    ),
                    child: const Icon(
                      Icons.add_location_alt_rounded,
                      color: AppConstants.posGreenDark,
                      size: 21,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Add Business Location',
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          '${widget.location.name} (Business #${widget.location.businessId} • Location #${widget.location.id})',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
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
                    onPressed: _saving ? null : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            if (_errorText != null)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                color: AppConstants.posRedLight,
                child: Text(
                  _errorText!,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posRed,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            Expanded(
              child: isOffline
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'The POS is currently offline. Please switch to Online Mode to select and save the business location.',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            color: AppConstants.posTextMedium,
                            fontWeight: FontWeight.w600,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    )
                  : Stack(
                      children: [
                        GoogleMapWebView(
                          url: _pickerUrl(),
                          onMessage: _handleMessage,
                        ),
                        if (_saving)
                          ColoredBox(
                            color: Colors.white.withValues(alpha: 0.72),
                            child: const Center(
                              child: CircularProgressIndicator(
                                color: AppConstants.posGreen,
                              ),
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
