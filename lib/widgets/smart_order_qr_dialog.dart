import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
// ignore: depend_on_referenced_packages
import 'package:qr/qr.dart';

import '../constants/app_constants.dart';
import '../services/business_module_service.dart';
import '../services/printer_service.dart';
import '../services/receipt_service.dart';
import '../utils/api_error_helper.dart';
import '../widgets/api_error_toaster.dart';

// ═════════════════════════════════════════════════════════════════════════════
// QR CODE CANVAS PAINTER & WIDGET (Instant zero-dependency offline rendering)
// ═════════════════════════════════════════════════════════════════════════════

class QrCodePainter extends CustomPainter {
  final QrImage qrImage;
  final Color color;

  QrCodePainter({
    required this.qrImage,
    this.color = const Color(0xFF111827),
  });

  @override
  void paint(Canvas canvas, Size size) {
    final count = qrImage.moduleCount;
    if (count == 0) return;
    final squareSize = size.width / count;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    for (int x = 0; x < count; x++) {
      for (int y = 0; y < count; y++) {
        if (qrImage.isDark(y, x)) {
          final rect = Rect.fromLTWH(
            x * squareSize,
            y * squareSize,
            squareSize,
            squareSize,
          );
          canvas.drawRect(rect, paint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant QrCodePainter oldDelegate) =>
      oldDelegate.qrImage != qrImage || oldDelegate.color != color;
}

class QrCodeView extends StatelessWidget {
  final String data;
  final double size;
  final Color color;

  const QrCodeView({
    super.key,
    required this.data,
    this.size = 200,
    this.color = const Color(0xFF111827),
  });

  @override
  Widget build(BuildContext context) {
    try {
      final qrCode = QrCode.fromData(
        data: data,
        errorCorrectLevel: QrErrorCorrectLevel.M,
      );
      final qrImage = QrImage(qrCode);

      return CustomPaint(
        size: Size(size, size),
        painter: QrCodePainter(qrImage: qrImage, color: color),
      );
    } catch (_) {
      return Container(
        width: size,
        height: size,
        color: const Color(0xFFF9FAFB),
        child: const Center(
          child: Icon(Icons.qr_code_2_rounded, size: 80, color: AppConstants.posGreenDark),
        ),
      );
    }
  }
}

class SmartOrderQrDialog extends StatefulWidget {
  final String title;
  final String subtitle;
  final Future<Map<String, dynamic>?> Function() fetchQr;
  final String defaultUrl;
  final String? forcedUrl;
  final String placardTitle;
  final String placardSubtitle;
  final String placardType;
  final String fileNamePrefix;
  final String? infoText;
  final bool requireDynamicToken;
  final bool requireSmartOrderingModule;

  const SmartOrderQrDialog({
    super.key,
    required this.title,
    required this.subtitle,
    required this.fetchQr,
    required this.defaultUrl,
    this.forcedUrl,
    required this.placardTitle,
    required this.placardSubtitle,
    this.placardType = 'SMART ORDERING PLACARD',
    required this.fileNamePrefix,
    this.infoText,
    this.requireDynamicToken = false,
    this.requireSmartOrderingModule = true,
  });

  static Future<void> show({
    required BuildContext context,
    required String title,
    required String subtitle,
    required Future<Map<String, dynamic>?> Function() fetchQr,
    required String defaultUrl,
    String? forcedUrl,
    required String placardTitle,
    required String placardSubtitle,
    String placardType = 'SMART ORDERING PLACARD',
    required String fileNamePrefix,
    String? infoText,
    bool requireDynamicToken = false,
    bool requireSmartOrderingModule = true,
  }) {
    return showDialog(
      context: context,
      builder: (ctx) => SmartOrderQrDialog(
        title: title,
        subtitle: subtitle,
        fetchQr: fetchQr,
        defaultUrl: defaultUrl,
        forcedUrl: forcedUrl,
        placardTitle: placardTitle,
        placardSubtitle: placardSubtitle,
        placardType: placardType,
        fileNamePrefix: fileNamePrefix,
        infoText: infoText,
        requireDynamicToken: requireDynamicToken,
        requireSmartOrderingModule: requireSmartOrderingModule,
      ),
    );
  }

  @override
  State<SmartOrderQrDialog> createState() => _SmartOrderQrDialogState();
}

class _SmartOrderQrDialogState extends State<SmartOrderQrDialog> {
  late Future<Map<String, dynamic>?> _qrFuture;
  bool _isPrinting = false;
  bool _qrReady = false;
  String? _loadedUrl;
  String? _loadedQrDataUrl;

  @override
  void initState() {
    super.initState();
    _loadQr();
  }

  void _loadQr() {
    _qrReady = false;
    _loadedUrl = null;
    _loadedQrDataUrl = null;
    _qrFuture = widget.fetchQr().then((data) {
      if (mounted) {
        final hasDynamicToken = (data?['token']?.toString().trim() ?? '').isNotEmpty;
        final resolvedUrl = widget.forcedUrl ??
            data?['qr_url'] as String? ??
            data?['target_url'] as String? ??
            data?['url'] as String?;
        final isValid = widget.requireDynamicToken
            ? (data != null &&
                data['success'] == true &&
                hasDynamicToken &&
                resolvedUrl != null &&
                resolvedUrl.isNotEmpty)
            : true;
        setState(() {
          _qrReady = isValid;
          _loadedUrl = isValid ? (resolvedUrl ?? widget.defaultUrl) : null;
          _loadedQrDataUrl = (isValid && widget.forcedUrl == null)
              ? (data?['qr_data_url'] as String? ?? data?['qrCode'] as String?)
              : null;
        });
      }
      return data;
    });
  }

  Future<void> _handlePrint(String qrUrl, String? qrDataUrl) async {
    setState(() => _isPrinting = true);
    try {
      Uint8List? qrImageBytes;
      if (widget.forcedUrl == null && qrDataUrl != null && qrDataUrl.contains(',')) {
        try {
          qrImageBytes = base64Decode(qrDataUrl.split(',').last);
        } catch (_) {}
      }

      final bizName = await ReceiptService.resolveBusinessName() ?? 'IQ Restaurant POS';
      final res = await PrinterService.instance.printQrPlacard(
        title: widget.placardTitle,
        subtitle: widget.placardSubtitle,
        qrUrl: qrUrl,
        qrImageBytes: qrImageBytes,
        restaurantName: bizName,
        placardType: widget.placardType,
        instructionText: widget.infoText,
      );

      if (!mounted) return;

      if (res.success) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('✅ QR Placard sent directly to printer (${res.printerName ?? "Printer"}).'),
            backgroundColor: AppConstants.posGreenDark,
            duration: const Duration(seconds: 4),
          ),
        );
      } else {
        setState(() => _isPrinting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res.error ?? 'Failed to send to RPrinter.'),
            backgroundColor: AppConstants.posRed,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isPrinting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Printing error: $e'),
            backgroundColor: AppConstants.posRed,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 16, 0),
      contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.qr_code_2_rounded, size: 22, color: AppConstants.posGreenDark),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  style: GoogleFonts.inter(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 2),
                Text(
                  widget.subtitle,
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
            onPressed: () => Navigator.pop(context),
            splashRadius: 18,
          ),
        ],
      ),
      content: SizedBox(
        width: 380,
        child: FutureBuilder<Map<String, dynamic>?>(
          future: _qrFuture,
          builder: (ctx, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const SizedBox(
                height: 260,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: AppConstants.posGreen),
                      SizedBox(height: 14),
                      Text('Generating QR Code...', style: TextStyle(fontSize: 13, color: AppConstants.posTextMedium)),
                    ],
                  ),
                ),
              );
            }

            final data = snapshot.data;
            final qrDataUrl = data?['qr_data_url'] as String? ?? data?['qrCode'] as String?;
            final resolvedApiUrl = widget.forcedUrl ??
                data?['qr_url'] as String? ??
                data?['target_url'] as String? ??
                data?['url'] as String?;
            final hasToken = (data?['token']?.toString().trim() ?? '').isNotEmpty;
            final dynamicMissing = widget.requireDynamicToken &&
                (snapshot.hasError ||
                    data == null ||
                    data['success'] != true ||
                    !hasToken ||
                    resolvedApiUrl == null ||
                    resolvedApiUrl.isEmpty);

            if (dynamicMissing) {
              final errMsg = ApiErrorHelper.sanitizeFailureMessage(
                data?['message']?.toString(),
                isConnectivityError: snapshot.hasError || data == null,
              );
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (context.mounted) {
                  ApiErrorToaster.showIfStandardFailure(
                    context,
                    message: errMsg,
                  );
                }
              });
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline_rounded, size: 42, color: AppConstants.posRed),
                        const SizedBox(height: 10),
                        Text(
                          errMsg,
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posRed,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: () => setState(_loadQr),
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            }

            final qrUrl = resolvedApiUrl ?? widget.defaultUrl;
            _loadedUrl = qrUrl;
            _loadedQrDataUrl = widget.forcedUrl == null ? qrDataUrl : null;

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // QR Box
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.04),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: (widget.forcedUrl == null && qrDataUrl != null && qrDataUrl.contains(','))
                      ? Image.memory(
                          base64Decode(qrDataUrl.split(',').last),
                          width: 200,
                          height: 200,
                          fit: BoxFit.contain,
                        )
                      : QrCodeView(
                          data: qrUrl,
                          size: 200,
                        ),
                ),
                const SizedBox(height: 16),
                Text(
                  widget.infoText ??
                      'Customers can scan this QR code with their mobile device to view the menu and place orders.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: AppConstants.posTextMedium,
                    height: 1.35,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            );
          },
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.pop(context),
          style: OutlinedButton.styleFrom(
            side: const BorderSide(color: AppConstants.posBorderMedium),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          ),
          child: Text(
            'Close',
            style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
        if (!widget.requireSmartOrderingModule ||
            BusinessModuleService.instance.isSmartOrderingEnabled())
          ElevatedButton.icon(
            onPressed: (_isPrinting || (widget.requireDynamicToken && !_qrReady))
                ? null
                : () {
                    final url = _loadedUrl ?? widget.defaultUrl;
                    _handlePrint(url, _loadedQrDataUrl);
                  },
            icon: _isPrinting
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.print_rounded, size: 16, color: Colors.white),
            label: Text(
              _isPrinting ? 'Printing...' : 'Print QR Playcard',
              style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0F766E),
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
      ],
    );
  }
}
