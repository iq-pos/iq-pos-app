import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/printer_settings_model.dart';
import '../models/receipt_model.dart';
import '../printing/esc_pos.dart';
import '../services/post_payment_receipt_coordinator.dart';
import '../services/print_gate.dart';
import '../services/product_service.dart';
import '../services/settings_service.dart';
import '../services/terminal_service.dart';
import '../state/product_catalog.dart';
import '../utils/api_error_helper.dart';
import '../utils/currency.dart';
import '../utils/refund_calculator.dart';
import 'api_error_toaster.dart';

// `formatCurrency` now lives in utils/currency.dart so the cart can share it;
// re-exported here because callers already import it from this file.
export '../utils/currency.dart' show formatCurrency;

enum _PrintState { printing, ok, noPrinter, error }

class ReceiptLoadPayload {
  final ReceiptOrder order;
  final List<ReceiptItem> items;
  final String? businessName;
  final PostPaymentReceiptJob? externalJob;

  const ReceiptLoadPayload({
    required this.order,
    required this.items,
    this.businessName,
    this.externalJob,
  });
}

/// Shows the receipt preview and fires the print job, mirroring
/// `components/orders/ReceiptPreview.jsx`.
///
/// The store logo, address lines and phone number shown on screen come from
/// the default printer, exactly like the JavaScript caller; the actual print
/// job re-resolves them per enabled printer inside [PrinterService.printReceipt].
///
/// On a Sub terminal this shows nothing and prints nothing unless [forceShowPreview]
/// or [loadReceipt] is provided.
Future<bool?> showReceiptPreview({
  required BuildContext context,
  ReceiptOrder? order,
  List<ReceiptItem>? items,
  String? businessName,
  Future<ReceiptLoadPayload> Function()? loadReceipt,
  bool forceShowPreview = false,
}) {
  if (!forceShowPreview && loadReceipt == null) {
    if (!PrintGate.allowed) {
      return Future<bool?>.value(null);
    }

    if (!TerminalService.instance.isCurrentTerminalReceiptPrintEnabled()) {
      return Future<bool?>.value(null);
    }
  }

  return showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ReceiptPreviewDialog(
      order: order,
      items: items,
      businessName: businessName,
      loadReceipt: loadReceipt,
    ),
  );
}

class ReceiptPreviewDialog extends StatefulWidget {
  final ReceiptOrder? order;
  final List<ReceiptItem>? items;
  final String? businessName;
  final Future<ReceiptLoadPayload> Function()? loadReceipt;

  const ReceiptPreviewDialog({
    super.key,
    this.order,
    this.items,
    this.businessName,
    this.loadReceipt,
  });

  @override
  State<ReceiptPreviewDialog> createState() => _ReceiptPreviewDialogState();
}

class _ReceiptPreviewDialogState extends State<ReceiptPreviewDialog> {
  _PrintState _state = _PrintState.printing;
  String? _statusPrinterName;
  String? _statusMessage;

  bool _isLoadingReceipt = false;
  String? _receiptError;
  bool _isSyncRequired = false;
  List<int> _pendingProductIds = const [];
  List<int> _pendingModifierIds = const [];
  List<int> _pendingModifierSetIds = const [];
  bool _hasModifierChanges = false;
  bool _isUpdatingSync = false;
  ReceiptOrder? _order;
  List<ReceiptItem>? _items;
  String? _resolvedBusinessName;

  PrinterSettings? _defaultPrinter;
  Uint8List? _logoBytes;
  OrderReceiptDisplaySettings _receiptDisplay =
      const OrderReceiptDisplaySettings();
  String? _loggedInUserName;
  String? _loggedInUserRole;

  PostPaymentReceiptJob? _attachedJob;
  VoidCallback? _jobListener;

  @override
  void initState() {
    super.initState();
    _syncFromWidget();
  }

  @override
  void dispose() {
    // Detach UI listener only — NEVER cancel/dispose the background job so
    // customer receipt printing, kitchen printing, and settlement always finish.
    _detachJobListener();
    super.dispose();
  }

  void _detachJobListener() {
    if (_attachedJob != null && _jobListener != null) {
      _attachedJob!.liveState.removeListener(_jobListener!);
    }
    _attachedJob = null;
    _jobListener = null;
  }

  void _applyLiveState(ReceiptPreviewLiveState s) {
    _state = switch (s.printState) {
      PostPaymentPrintState.printing => _PrintState.printing,
      PostPaymentPrintState.ok => _PrintState.ok,
      PostPaymentPrintState.noPrinter => _PrintState.noPrinter,
      PostPaymentPrintState.error => _PrintState.error,
    };
    _statusPrinterName = s.statusPrinterName;
    _statusMessage = s.statusMessage;
    if (s.defaultPrinter != null) _defaultPrinter = s.defaultPrinter;
    if (s.logoBytes != null) _logoBytes = s.logoBytes;
    _receiptDisplay = s.receiptDisplay;
    _loggedInUserName = s.loggedInUserName;
    _loggedInUserRole = s.loggedInUserRole;
    if (s.businessName != null && s.businessName!.trim().isNotEmpty) {
      _resolvedBusinessName = s.businessName;
    }
    if (_order != null &&
        ((s.pointsEarned != null && s.pointsEarned != _order!.pointsEarned) ||
            (s.pointsRedeemed != null &&
                s.pointsRedeemed != _order!.pointsRedeemed))) {
      _order = _order!.copyWithPoints(
        pointsEarned: s.pointsEarned,
        pointsRedeemed: s.pointsRedeemed,
      );
    }
  }

  void _attachJob(PostPaymentReceiptJob job) {
    _detachJobListener();
    _attachedJob = job;
    _applyLiveState(job.liveState.value);
    _jobListener = () {
      if (!mounted) return;
      setState(() {
        _applyLiveState(job.liveState.value);
      });
    };
    job.liveState.addListener(_jobListener!);
  }

  @override
  void didUpdateWidget(covariant ReceiptPreviewDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.order != widget.order ||
        oldWidget.items != widget.items ||
        oldWidget.businessName != widget.businessName ||
        oldWidget.loadReceipt != widget.loadReceipt) {
      _syncFromWidget();
    }
  }

  void _syncFromWidget() {
    _detachJobListener();
    if (widget.loadReceipt != null) {
      _isLoadingReceipt = true;
      _receiptError = null;
      _loadReceiptData();
    } else {
      _isLoadingReceipt = false;
      _receiptError = null;
      _order = widget.order;
      _items = widget.items;
      _resolvedBusinessName = widget.businessName;
      _run();
    }
  }

  Future<void> _loadReceiptData() async {
    try {
      final payload = await widget.loadReceipt!();
      if (!mounted) return;
      setState(() {
        _isLoadingReceipt = false;
        _isSyncRequired = false;
        _order = payload.order;
        _items = payload.items;
        _resolvedBusinessName = payload.businessName ?? widget.businessName;
        if (payload.externalJob != null) {
          _attachJob(payload.externalJob!);
        }
      });
      if (payload.externalJob == null) {
        _run();
      }
    } on ProductSyncRequiredException catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingReceipt = false;
        _isSyncRequired = true;
        _pendingProductIds = e.pendingProductIds;
        _pendingModifierIds = e.pendingModifierIds;
        _pendingModifierSetIds = e.pendingModifierSetIds;
        _hasModifierChanges = e.hasModifierUpdates;
        _receiptError = e.message;
      });
    } catch (err) {
      if (!mounted) return;
      final raw = err.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
      final sanitized = ApiErrorHelper.sanitizeFailureMessage(raw);
      ApiErrorToaster.showIfStandardFailure(context, message: sanitized);
      setState(() {
        _isLoadingReceipt = false;
        _isSyncRequired = false;
        _receiptError = sanitized;
      });
    }
  }

  Future<void> _handleSyncFromReceiptError() async {
    if (_isUpdatingSync) return;
    setState(() {
      _isUpdatingSync = true;
      _receiptError = null;
      _isLoadingReceipt = true;
    });
    final ok = await ProductCatalog.instance.syncUpdatedProducts(
      _pendingProductIds,
      modifierIds: _pendingModifierIds,
      modifierSetIds: _pendingModifierSetIds,
      syncModifiersToo: _hasModifierChanges,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(false);
    } else {
      final errMsg = ApiErrorHelper.sanitizeFailureMessage(
        ProductCatalog.instance.lastError,
      );
      ApiErrorToaster.showIfStandardFailure(context, message: errMsg);
      setState(() {
        _isUpdatingSync = false;
        _isLoadingReceipt = false;
        _isSyncRequired = true;
        _receiptError = errMsg;
      });
    }
  }

  void _run() {
    final currentOrder = _order;
    final currentItems = _items;
    if (currentOrder == null || currentItems == null) return;
    final job = PostPaymentReceiptCoordinator.instance.startCustomerReceiptJob(
      order: currentOrder,
      items: currentItems,
      initialBusinessName: _resolvedBusinessName ?? widget.businessName,
    );
    _attachJob(job);
  }

  String? get _businessName {
    final fromPrinter = _defaultPrinter?.businessName;
    if (fromPrinter != null && fromPrinter.isNotEmpty) return fromPrinter;
    return _resolvedBusinessName ?? widget.businessName;
  }

  String get _statusText {
    switch (_state) {
      case _PrintState.printing:
        return 'Sending to printer…';
      case _PrintState.ok:
        return 'Printed to ${_statusPrinterName ?? ''}.';
      case _PrintState.noPrinter:
      case _PrintState.error:
        return _statusMessage ?? 'The printer is no longer connected.';
    }
  }

  Color get _statusColor {
    switch (_state) {
      case _PrintState.ok:
        return AppConstants.posGreen;
      case _PrintState.error:
      case _PrintState.noPrinter:
        return AppConstants.posRed;
      default:
        return AppConstants.posTextMedium;
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = _order;
    final items = _items ?? const <ReceiptItem>[];
    final dateObj = order?.createdAt ?? DateTime.now();
    final formattedDate = formatReceiptDate(dateObj);
    final formattedTime = formatReceiptTime(dateObj);

    final addrLines = [
      _defaultPrinter?.addrLine1,
      _defaultPrinter?.addrLine2,
      _defaultPrinter?.addrLine3,
      _defaultPrinter?.addrLine4,
      _defaultPrinter?.phoneNumber,
    ].where((l) => l != null && l.isNotEmpty).cast<String>().toList();

    final taxVal = order?.taxAmount ?? 0;
    final discVal = order?.discount ?? 0;
    final displayItems = order != null ? ReceiptData.partitionItemsForDisplay(items) : const <ReceiptItem>[];
    final previewReceiptData = order == null
        ? null
        : ReceiptData(
            order: order,
            items: items,
            showUserNameOnReceipt: _receiptDisplay.showUserName,
            showUserRoleOnReceipt: _receiptDisplay.effectiveShowUserRole,
            showCustomerDetailsOnReceipt: _receiptDisplay.showCustomerName,
            receiptUserName: _loggedInUserName,
            receiptUserRole: _loggedInUserRole,
            showProductTaxInSummary: _receiptDisplay.showProductTaxInSummary,
            productWiseTaxPrint: _receiptDisplay.productWiseTaxPrint,
          );
    final previewUserLine =
        previewReceiptData != null ? formatReceiptUserLine(previewReceiptData) : null;
    final previewCustomerLines = previewReceiptData != null
        ? formatReceiptCustomerLines(previewReceiptData)
        : const <String>[];

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          maxWidth: 340,
          minHeight: 460,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ── Header ──
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              decoration: const BoxDecoration(
                border: Border(
                    bottom: BorderSide(color: AppConstants.posBorder)),
              ),
              child: Column(
                children: [
                  Text('Receipt',
                      style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                  const SizedBox(height: 2),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (_state == _PrintState.printing && !_isLoadingReceipt && _receiptError == null)
                        const Padding(
                          padding: EdgeInsets.only(right: 6),
                          child: SizedBox(
                            width: 10,
                            height: 10,
                            child: CircularProgressIndicator(
                                strokeWidth: 1.6,
                                color: AppConstants.posTextMedium),
                          ),
                        ),
                      Flexible(
                        child: Text(
                          _isLoadingReceipt
                              ? 'Preparing receipt…'
                              : (_receiptError != null
                                  ? 'Receipt error'
                                  : _statusText),
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                              fontSize: 11,
                              color: _isLoadingReceipt
                                  ? AppConstants.posTextMedium
                                  : (_receiptError != null
                                      ? AppConstants.posRed
                                      : _statusColor)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            if (_isLoadingReceipt)
              Flexible(
                child: SizedBox(
                  height: 380,
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(
                          width: 36,
                          height: 36,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.8,
                            color: AppConstants.posGreen,
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Preparing receipt...',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (_receiptError != null)
              Flexible(
                child: SizedBox(
                  height: 320,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: AppConstants.posRedLight,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.error_outline_rounded,
                              color: AppConstants.posRed,
                              size: 26,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Unable to Load Receipt',
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _receiptError!,
                            textAlign: TextAlign.center,
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              color: AppConstants.posRed,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              )
            else if (order != null)
              // ── Receipt body — mirrors the printed layout ──
              Flexible(
                child: SingleChildScrollView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                child: DefaultTextStyle(
                  style: GoogleFonts.robotoMono(
                      fontSize: 11.5,
                      height: 1.5,
                      color: Colors.black).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Store logo
                      if (_logoBytes != null) ...[
                        Center(
                          child: SizedBox(
                            width: 76,
                            height: 76,
                            child: Image.memory(_logoBytes!,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) =>
                                    const SizedBox.shrink()),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],

                      // Store name
                      Text(_businessName ?? '',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.robotoMono(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.black).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),

                      // Address & phone lines
                      for (final line in addrLines)
                        Text(line,
                            textAlign: TextAlign.center,
                            style: GoogleFonts.robotoMono(
                                fontSize: 10,
                                color: Colors.black87).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),

                      _sep(),

                      if (previewUserLine != null) ...[
                        Text(
                          previewUserLine,
                          textAlign: TextAlign.center,
                          style: GoogleFonts.robotoMono(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.black87,
                          ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                        ),
                      ],
                      for (final custLine in previewCustomerLines)
                        Text(
                          custLine,
                          textAlign: TextAlign.left,
                          style: GoogleFonts.robotoMono(
                            fontSize: 10,
                            fontWeight: FontWeight.w500,
                            color: Colors.black87,
                          ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                        ),

                      // Date & time
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Date: $formattedDate',
                              style: GoogleFonts.robotoMono(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.black87).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),
                          Text('Time: $formattedTime',
                              style: GoogleFonts.robotoMono(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.black87).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),
                        ],
                      ),

                      _sep(),

                      Text(order.orderNumber ?? '',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.robotoMono(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Colors.black).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),

                      if (order.orderType == 'DineIn') ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              'Pax: ${order.pax != null && order.pax! > 0 ? order.pax! : 1}',
                              style: GoogleFonts.robotoMono(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Colors.black87,
                              ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                            ),
                            Text(
                              (order.tableName?.trim() ?? '').isEmpty
                                  ? 'Table: -'
                                  : ((order.tableName?.trim() ?? '').toLowerCase().startsWith('table')
                                      ? (order.tableName?.trim() ?? '')
                                      : 'Table: ${order.tableName?.trim() ?? ''}'),
                              style: GoogleFonts.robotoMono(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: Colors.black87,
                              ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                        _sep(),
                      ] else if (order.orderType == 'Delivery') ...[
                        Text(
                          'Food Delivery',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.robotoMono(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.black87,
                          ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                        ),
                        if (order.deliveryAddress != null && order.deliveryAddress!.isNotEmpty)
                          Text(
                            'Addr: ${order.deliveryAddress}',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.robotoMono(
                              fontSize: 10,
                              color: Colors.black87,
                            ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                          ),
                        if (order.deliveryPartnerName != null && order.deliveryPartnerName!.isNotEmpty)
                          Text(
                            'Partner: ${order.deliveryPartnerName}',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.robotoMono(
                              fontSize: 10,
                              color: Colors.black87,
                            ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                          ),
                        _sep(),
                      ] else if (order.orderType == 'QuickSale' || order.orderType == 'Quick Sale') ...[
                        Text(
                          'Quick Sale',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.robotoMono(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.black87,
                          ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                        ),
                        _sep(),
                      ],

                      Text('Order Receipt',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.robotoMono(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Colors.black).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),

                      _sep(),

                      // Item table
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(width: 32, child: _th('QTY')),
                          Expanded(child: _th('PRODUCT NAME')),
                          _th('PRICE', alignRight: true),
                        ],
                      ),
                      const SizedBox(height: 4),
                      for (final item in displayItems) ...[
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 32,
                              child: Text('${item.quantity}×',
                                  style: GoogleFonts.robotoMono(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: item.isRefunded
                                          ? const Color(0xFFB45309)
                                          : Colors.black87).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),
                            ),
                            Expanded(
                              child: Text(
                                  item.isRefunded
                                      ? '${item.name} (Refunded)'
                                      : item.name,
                                  style: GoogleFonts.robotoMono(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: item.isRefunded
                                          ? const Color(0xFFB45309)
                                          : Colors.black).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),
                            ),
                            Text(formatCurrency(item.lineTotal),
                                style: GoogleFonts.robotoMono(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: item.isRefunded
                                        ? const Color(0xFFB45309)
                                        : Colors.black).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),
                          ],
                        ),
                        for (final ci in item.comboItems) ...[
                          _subLine(ci.name),
                          for (final cm in ci.modifiers) _nestedSubLine(cm.name),
                        ],
                        for (final m in item.selectedModifiers)
                          _subLine(m.name),
                        if (item.hasNotes)
                          Padding(
                            padding: const EdgeInsets.only(left: 32, top: 2, bottom: 2),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Padding(
                                  padding: EdgeInsets.only(top: 1),
                                  child: Icon(
                                    Icons.sticky_note_2_rounded,
                                    size: 12.5,
                                    color: Color(0xFFB45309),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    'Note: ${item.notes!.trim()}',
                                    style: GoogleFonts.robotoMono(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: const Color(0xFF92400E),
                                    ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        if (_receiptDisplay.productWiseTaxPrint &&
                            item.shouldShowProductTax)
                          _subLine(
                            'Product Tax – ${formatCurrency(item.productTaxAmount)}',
                          ),
                      ],

                      _sep(),

                      if (!order.hasCoupon) ...[
                        _totalRow('Subtotal', formatCurrency(order.subtotal)),

                        for (final row in order.summaryTaxDisplayRows(
                          consolidateProductTax:
                              _receiptDisplay.effectiveShowProductTaxInSummary,
                          fallbackTaxLabel: order.taxPercentage != null &&
                                  order.taxPercentage != 0
                              ? 'Tax (${jsNumberToString(order.taxPercentage!)}%)'
                              : 'Tax',
                          fallbackItems: items,
                        ))
                          _totalRow(row.label, '+ ${formatCurrency(row.amount)}'),

                        if (discVal > 0)
                          _totalRow('Discount', '− ${formatCurrency(discVal)}'),
                      ] else ..._buildCouponTotalsRows(order, taxVal, discVal),

                      if (order.deliveryFee > 0)
                        _totalRow('Delivery Fee', '+ ${formatCurrency(order.deliveryFee)}'),

                      if (order.hasRoundOff) ...[
                        _totalRow(
                          'Total',
                          formatCurrency(order.effectiveOriginalAmount),
                        ),
                        _totalRow(
                          'Round-Off (${order.effectiveRoundOffType})',
                          (order.roundOffAmount ?? 0) > 0
                              ? '+ ${formatCurrency(order.roundOffAmount)}'
                              : '− ${formatCurrency((order.roundOffAmount ?? 0).abs())}',
                          color: (order.roundOffAmount ?? 0) > 0
                              ? AppConstants.posGreenDark
                              : AppConstants.posRed,
                        ),
                        _totalRow(
                          'Payable Amount',
                          formatCurrency(order.effectivePayableAmount),
                          bold: true,
                        ),
                      ] else ...[
                        _totalRow('Total', formatCurrency(order.total),
                            bold: true),
                      ],

                      if (order.paymentMethod != null &&
                          order.paymentMethod!.trim().isNotEmpty) ...[
                        if (order.isSplitPayment &&
                            order.splitPayments != null &&
                            order.splitPayments!.isNotEmpty) ...[
                          _totalRow('Payment', 'Split'),
                          for (final split in order.splitPayments!)
                            _totalRow(
                              '  ${split['payment_method']?.toString().trim() ?? split['method']?.toString().trim() ?? 'Other'}',
                              formatCurrency(AppConstants.parseDouble(split['amount'])),
                            ),
                        ] else
                          _totalRow('Payment', order.paymentMethod!.trim()),
                      ],
                      if (order.pointsRedeemed > 0)
                        _totalRow('Points Redeemed', '${order.pointsRedeemed} pts'),
                      if (order.pointsEarned > 0)
                        _totalRow(
                          'Points Earned',
                          '+${order.pointsEarned} pts',
                          bold: true,
                          color: AppConstants.posGreenDark,
                        ),
                      if (order.totalRefundedAmount > 0) ...[
                        _totalRow(
                          'Refunded Amount',
                          '− ${formatCurrency(order.totalRefundedAmount)}',
                          color: const Color(0xFFB45309),
                        ),
                        _totalRow(
                          'Net Amount',
                          formatCurrency(order.netAmount),
                          bold: true,
                        ),
                        if (order.hasProportionalRefundDetails) ...[
                          _sep(),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              'Remaining After Refund',
                              style: GoogleFonts.robotoMono(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Colors.black87,
                              ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                            ),
                          ),
                          const SizedBox(height: 2),
                          _totalRow(
                            'Rem. Subtotal',
                            formatCurrency(order.remainingSummary.subtotal),
                          ),
                          if ((order.discount ?? 0) > 0)
                            _totalRow(
                              'Rem. Discount',
                              '− ${formatCurrency(order.remainingSummary.discountAmount)}',
                            ),
                          ...() {
                            final remSplit = RefundCalculator.splitCouponAmountProportional(
                              order.remainingSummary.couponAmount,
                              order.beforeGstCouponDiscount,
                              order.afterGstCouponDiscount,
                              order.couponDeductionMode ?? 'after_gst',
                            );
                            return [
                              if (remSplit.beforeGst > 0)
                                _totalRow(
                                  'Rem. Coupon',
                                  '− ${formatCurrency(remSplit.beforeGst)}',
                                  color: AppConstants.posGreenDark,
                                ),
                              if ((order.taxAmount ?? 0) > 0 ||
                                  order.hasProductWiseTax)
                                if (order.hasDetailedTaxBreakdown)
                                  for (final t in order.effectiveRemainingTaxBreakdown)
                                    _totalRow(
                                      'Rem. ${t.displayLabel}',
                                      '+ ${formatCurrency(t.taxAmount)}',
                                    )
                                else
                                  _totalRow(
                                    'Rem. Tax',
                                    '+ ${formatCurrency(order.remainingSummary.taxAmount)}',
                                  ),
                              if (remSplit.afterGst > 0)
                                _totalRow(
                                  'Rem. Coupon',
                                  '− ${formatCurrency(remSplit.afterGst)}',
                                  color: AppConstants.posGreenDark,
                                ),
                            ];
                          }(),
                          if (order.remainingSummary.hasRoundOff ||
                              (order.hasRoundOff && order.remainingSummary.payableAmount > 0)) ...[
                            _totalRow(
                              'Rem. Total',
                              formatCurrency(order.remainingSummary.originalAmount),
                            ),
                            _totalRow(
                              'Rem. Round-Off (${order.effectiveRoundOffType})',
                              order.remainingSummary.roundOffAmount == 0
                                  ? formatCurrency(0)
                                  : '${order.remainingSummary.roundOffAmount > 0 ? '+ ' : '− '}${formatCurrency(order.remainingSummary.roundOffAmount.abs())}',
                              color: order.remainingSummary.roundOffAmount > 0
                                  ? AppConstants.posGreenDark
                                  : (order.remainingSummary.roundOffAmount < 0 ? AppConstants.posRed : null),
                            ),
                            _totalRow(
                              'Rem. Payable Amount',
                              formatCurrency(order.remainingSummary.payableAmount),
                              bold: true,
                              color: AppConstants.posGreenDark,
                            ),
                          ] else
                            _totalRow(
                              'Rem. Final Total',
                              formatCurrency(order.remainingSummary.finalTotal),
                            bold: true,
                          ),
                        ],
                      ],
                      if (order.refundDestinationTotals.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Refund Details',
                            style: GoogleFonts.robotoMono(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: Colors.black87,
                            ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                          ),
                        ),
                        for (final d in order.refundDestinationTotals)
                          if (AppConstants.parseDouble(d['amount']) > 0)
                            _totalRow(
                              '  ${d['refund_method']} Refund',
                              formatCurrency(AppConstants.parseDouble(d['amount'])),
                            ),
                        if (order.totalRefundedAmount > 0 || order.total != null)
                          _totalRow(
                            '  Total Refunded',
                            formatCurrency(order.totalRefundedAmount > 0
                                ? order.totalRefundedAmount
                                : order.total!),
                            bold: true,
                          ),
                      ],

                      _sep(),

                      Text('Thank You!',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.robotoMono(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Colors.black).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),
                      const SizedBox(height: 4),
                      Text('Powered by IQ POS',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.robotoMono(
                              fontSize: 9, color: Colors.black54).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),
                    ],
                  ),
                ),
              ),
            ),

            // ── Actions ──
            if (_receiptError != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: AppConstants.posBorder)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: ElevatedButton(
                        onPressed: _isUpdatingSync ? null : () => Navigator.of(context).pop(false),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppConstants.posTextMedium,
                          minimumSize: const Size.fromHeight(42),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                        child: Text('Close',
                            style: GoogleFonts.inter(
                                color: Colors.white, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                      ),
                    ),
                    if (_isSyncRequired) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: _isUpdatingSync ? null : _handleSyncFromReceiptError,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppConstants.posGreen,
                            minimumSize: const Size.fromHeight(42),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10)),
                          ),
                          child: Text('Update Product',
                              style: GoogleFonts.inter(
                                  color: Colors.white, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                        ),
                      ),
                    ],
                  ],
                ),
              )
            else if (!_isLoadingReceipt && order != null)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: AppConstants.posBorder)),
                ),
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppConstants.posGreen,
                    minimumSize: const Size.fromHeight(42),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  child: Text('Done',
                      style: GoogleFonts.inter(
                          color: Colors.white, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _sep() => const Padding(
        padding: EdgeInsets.symmetric(vertical: 6),
        child: _DashedLine(),
      );

  Widget _th(String label, {bool alignRight = false}) => Text(
        label,
        textAlign: alignRight ? TextAlign.right : TextAlign.left,
        style: GoogleFonts.robotoMono(
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            color: Colors.black87).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
      );

  Widget _subLine(String name) => Padding(
        padding: const EdgeInsets.only(left: 40),
        child: Text('↳ $name',
            style: GoogleFonts.robotoMono(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: Colors.black87).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),
      );

  Widget _nestedSubLine(String name) => Padding(
        padding: const EdgeInsets.only(left: 54),
        child: Text('• $name',
            style: GoogleFonts.robotoMono(
                fontSize: 10.0,
                fontWeight: FontWeight.w500,
                color: Colors.black54).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),
      );

  List<Widget> _buildCouponTotalsRows(
      ReceiptOrder order, double taxVal, double discVal) {
    final subVal = order.subtotal ?? 0.0;
    final beforeCoupons = order.beforeGstExpandedCoupons;
    final afterCoupons = order.afterGstExpandedCoupons;
    final beforeGstTotal = order.beforeGstCouponDiscount;
    final taxLabel = (order.taxPercentage != null && order.taxPercentage != 0)
        ? 'Tax (${jsNumberToString(order.taxPercentage!)}%)'
        : 'Tax';

    Widget buildCouponEntryRow(ReceiptCouponEntry entry) {
      final cname = entry.couponName.trim().isNotEmpty
          ? entry.couponName.trim()
          : 'Coupon Discount';
      return _totalRow(
        cname,
        '− ${formatCurrency(entry.actualDiscountAmount)}',
        color: AppConstants.posGreenDark,
      );
    }

    final taxableSubtotal =
        (subVal - discVal - beforeGstTotal).clamp(0.0, double.infinity);
    final totalInclGst = taxableSubtotal + taxVal;

    return [
      if (order.subtotal != null)
        _totalRow('Subtotal', formatCurrency(subVal)),
      if (discVal > 0) _totalRow('Discount', '− ${formatCurrency(discVal)}'),
      for (final c in beforeCoupons) buildCouponEntryRow(c),
      if ((discVal > 0 || beforeCoupons.isNotEmpty) && order.subtotal != null)
        _totalRow('Taxable Subtotal', formatCurrency(taxableSubtotal)),
      for (final row in order.summaryTaxDisplayRows(
        consolidateProductTax: _receiptDisplay.effectiveShowProductTaxInSummary,
        fallbackTaxLabel: taxLabel,
        fallbackItems: _items,
      ))
        _totalRow(row.label, '+ ${formatCurrency(row.amount)}'),
      if (afterCoupons.isNotEmpty) ...[
        if (order.subtotal != null)
          _totalRow('Total Incl. GST', formatCurrency(totalInclGst)),
        for (final c in afterCoupons) buildCouponEntryRow(c),
      ],
    ];
  }

  Widget _totalRow(String label, String value, {bool bold = false, Color? color}) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(label,
                style: GoogleFonts.robotoMono(
                    fontSize: 11.5,
                    fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                    color: color ?? (bold ? Colors.black : Colors.black87)).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),
          ),
          const SizedBox(width: 8),
          Text(value,
              style: GoogleFonts.robotoMono(
                  fontSize: 11.5,
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w600,
                  color: color ?? (bold ? Colors.black : Colors.black87)).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])),
        ],
      );
}

/// The dashed separator used between receipt sections.
class _DashedLine extends StatelessWidget {
  const _DashedLine();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const dashWidth = 3.0;
        const dashSpace = 3.0;
        final count =
            (constraints.maxWidth / (dashWidth + dashSpace)).floor();
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: List.generate(
            count < 0 ? 0 : count,
            (_) => const SizedBox(
              width: dashWidth,
              height: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(color: AppConstants.posBorderMedium),
              ),
            ),
          ),
        );
      },
    );
  }
}
