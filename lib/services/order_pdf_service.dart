import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../constants/app_constants.dart';
import '../models/receipt_model.dart';
import '../utils/refund_calculator.dart';
import 'settings_service.dart';

// ══════════════════════════════════════════════════════
//  ORDER PDF SERVICE
//
//  Generates a clean, professional IQ POS order invoice PDF
//  with a signature green-accented theme, structured item table,
//  and full money breakdown.
// ══════════════════════════════════════════════════════

class OrderPdfService {
  OrderPdfService._();
  static final OrderPdfService instance = OrderPdfService._();

  // Color Palette matching IQ POS Green Theme
  static const PdfColor brandGreen = PdfColor.fromInt(0xFF10B981);
  static const PdfColor darkGreen = PdfColor.fromInt(0xFF047857);
  static const PdfColor lightGreen = PdfColor.fromInt(0xFFECFDF5);
  static const PdfColor borderGreen = PdfColor.fromInt(0xFF10B981);
  static const PdfColor textBlack = PdfColor.fromInt(0xFF111827);
  static const PdfColor textDark = PdfColor.fromInt(0xFF374151);
  static const PdfColor textMuted = PdfColor.fromInt(0xFF6B7280);
  static const PdfColor bgMuted = PdfColor.fromInt(0xFFF9FAFB);

  /// Generates a PDF file for the given [order] data and saves it to a temporary file.
  Future<File> generateOrderPdf(Map<String, dynamic> order) async {
    final pdf = pw.Document();
    final receiptOrder = ReceiptOrder.fromOrderMap(order);
    final displayCfg =
        await SettingsService.instance.getOrderReceiptDisplaySettings();

    final orderNum = order['order_number'] as String? ?? 'ORD-0000';
    final items = order['items'] as List<dynamic>? ?? [];
    final subtotal = AppConstants.parseDouble(order['subtotal']);
    final discount = AppConstants.parseDouble(order['discount_amount']);
    final taxAmount = AppConstants.parseDouble(order['tax_amount']);
    final taxPct = AppConstants.parseDouble(order['tax_percentage']);
    final grandTotal = AppConstants.parseDouble(order['grand_total']);
    final totalRefunded = AppConstants.parseDouble(order['total_refunded_amount']);
    final status = order['order_status'] as String? ?? 'Completed';
    final createdAt = order['created_at'] as String? ?? '';
    final orderType = order['order_type'] as String? ?? 'QuickSale';
    final floorName = order['floor_name'] as String?;
    final tableName = order['table_name'] as String?;
    final customerName = order['customer_name'] as String?;
    final customerPhone = order['customer_phone'] as String?;
    final paymentMethod = order['payment_method'] as String? ?? order['payment_type'] as String?;

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              // ── 1. Header: Brand & Order Summary ──
              _buildHeader(orderNum, createdAt, status),
              pw.SizedBox(height: 14),

              // ── 2. Order & Customer Info Card ──
              _buildOrderInfoCard(
                orderType: orderType,
                floorName: floorName,
                tableName: tableName,
                customerName: customerName,
                customerPhone: customerPhone,
                paymentMethod: paymentMethod,
                receiptOrder: receiptOrder,
              ),
              pw.SizedBox(height: 18),

              // ── 3. Items Table ──
              _buildItemsTable(
                items,
                productWiseTaxPrint: displayCfg.productWiseTaxPrint,
              ),
              pw.SizedBox(height: 14),

              // ── 4. Totals Breakdown ──
              _buildTotalsSection(
                subtotal: subtotal,
                discount: discount,
                taxAmount: taxAmount,
                taxPct: taxPct,
                grandTotal: grandTotal,
                totalRefunded: totalRefunded,
                receiptOrder: receiptOrder,
                fallbackItems: ReceiptData.itemsFromOrderMap(order),
                consolidateProductTax:
                    displayCfg.effectiveShowProductTaxInSummary,
              ),

              pw.Spacer(),

              // ── 5. Footer ──
              _buildFooter(),
            ],
          );
        },
      ),
    );

    // Save to temporary file with clean filename
    final safeOrderNum = orderNum.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final filename = 'IQ_POS_Order_$safeOrderNum.pdf';
    final tempDir = await getTemporaryDirectory();
    final file = File(p.join(tempDir.path, filename));
    final bytes = await pdf.save();
    await file.writeAsBytes(bytes, flush: true);

    return file;
  }

  // ── Header Widget ──
  pw.Widget _buildHeader(String orderNum, String createdAt, String status) {
    final statusColor = status.toLowerCase() == 'cancelled' || status.toLowerCase() == 'canceled'
        ? const PdfColor.fromInt(0xFFEF4444)
        : darkGreen;
    final statusBg = status.toLowerCase() == 'cancelled' || status.toLowerCase() == 'canceled'
        ? const PdfColor.fromInt(0xFFFEE2E2)
        : lightGreen;

    return pw.Container(
      padding: const pw.EdgeInsets.only(bottom: 12),
      decoration: const pw.BoxDecoration(
        border: pw.Border(bottom: pw.BorderSide(color: brandGreen, width: 2)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Row(
                children: [
                  pw.Container(
                    width: 24,
                    height: 24,
                    decoration: pw.BoxDecoration(
                      color: brandGreen,
                      borderRadius: pw.BorderRadius.circular(6),
                    ),
                    alignment: pw.Alignment.center,
                    child: pw.Text(
                      'IQ',
                      style: pw.TextStyle(
                        color: PdfColors.white,
                        fontWeight: pw.FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  pw.SizedBox(width: 8),
                  pw.Text(
                    'IQ POS',
                    style: pw.TextStyle(
                      fontSize: 24,
                      fontWeight: pw.FontWeight.bold,
                      color: textBlack,
                    ),
                  ),
                ],
              ),
              pw.SizedBox(height: 4),
              pw.Text(
                'Order Invoice & Customer Receipt',
                style: const pw.TextStyle(fontSize: 11, color: textMuted),
              ),
            ],
          ),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                'Order #$orderNum',
                style: pw.TextStyle(
                  fontSize: 16,
                  fontWeight: pw.FontWeight.bold,
                  color: darkGreen,
                ),
              ),
              pw.SizedBox(height: 4),
              if (createdAt.isNotEmpty)
                pw.Text(
                  'Date: ${_formatDate(createdAt)}',
                  style: const pw.TextStyle(fontSize: 10, color: textDark),
                ),
              pw.SizedBox(height: 6),
              pw.Container(
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: pw.BoxDecoration(
                  color: statusBg,
                  borderRadius: pw.BorderRadius.circular(10),
                  border: pw.Border.all(color: statusColor, width: 0.8),
                ),
                child: pw.Text(
                  status.toUpperCase(),
                  style: pw.TextStyle(
                    fontSize: 9,
                    fontWeight: pw.FontWeight.bold,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Order Info Card ──
  pw.Widget _buildOrderInfoCard({
    required String orderType,
    String? floorName,
    String? tableName,
    String? customerName,
    String? customerPhone,
    String? paymentMethod,
    ReceiptOrder? receiptOrder,
  }) {
    final typeLabel = orderType == 'DineIn'
        ? 'Dine-In | ${floorName ?? 'Floor'} | ${tableName ?? 'Table'}'
        : (orderType == 'Delivery'
            ? 'Food Delivery${receiptOrder?.deliveryPartnerName != null ? ' | Rider: ${receiptOrder!.deliveryPartnerName}' : ''}'
            : 'Quick Sale / Takeaway');

    final hasCoupon = receiptOrder != null && receiptOrder.hasCoupon;
    final receiptCouponNames = receiptOrder?.expandedCoupons
            .map((c) => c.couponName.trim())
            .where((n) => n.isNotEmpty)
            .toList() ??
        const [];
    final couponSummaryParts = <String>[
      if (receiptCouponNames.isNotEmpty)
        receiptCouponNames.join(', ')
      else if (receiptOrder?.couponName != null &&
          receiptOrder!.couponName!.trim().isNotEmpty)
        receiptOrder.couponName!.trim(),
    ];

    return pw.Container(
      padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: pw.BoxDecoration(
        color: bgMuted,
        borderRadius: pw.BorderRadius.circular(8),
        border: pw.Border.all(color: const PdfColor.fromInt(0xFFD1FAE5), width: 1),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Expanded(
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  children: [
                    pw.Text('Service Type: ', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: textDark)),
                    pw.Text(typeLabel, style: const pw.TextStyle(fontSize: 10, color: textBlack)),
                  ],
                ),
                if ((customerName != null && customerName.isNotEmpty) || (customerPhone != null && customerPhone.isNotEmpty)) ...[
                  pw.SizedBox(height: 4),
                  pw.Row(
                    children: [
                      pw.Text('Customer: ', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: textDark)),
                      pw.Text(
                        customerName != null && customerName.isNotEmpty
                            ? '$customerName${customerPhone != null && customerPhone.isNotEmpty ? ' ($customerPhone)' : ''}'
                            : (customerPhone ?? ''),
                        style: const pw.TextStyle(fontSize: 10, color: textBlack),
                      ),
                    ],
                  ),
                ],
                if (receiptOrder?.deliveryAddress != null &&
                    receiptOrder!.deliveryAddress!.isNotEmpty) ...[
                  pw.SizedBox(height: 4),
                  pw.Text(
                    'Delivery Address: ${receiptOrder.deliveryAddress}',
                    style: pw.TextStyle(fontSize: 9.5, color: textDark),
                  ),
                ],
                if (hasCoupon && couponSummaryParts.isNotEmpty) ...[
                  pw.SizedBox(height: 4),
                  pw.Text(
                    'Coupon Applied: ${couponSummaryParts.join(' | ')}',
                    style: pw.TextStyle(
                      fontWeight: pw.FontWeight.bold,
                      fontSize: 9.5,
                      color: darkGreen,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (paymentMethod != null && paymentMethod.isNotEmpty)
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  children: [
                    pw.Text('Payment: ', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: textDark)),
                    pw.Text(
                      (receiptOrder?.isSplitPayment == true ? 'SPLIT' : paymentMethod).toUpperCase(),
                      style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 10, color: darkGreen),
                    ),
                  ],
                ),
                if (receiptOrder?.isSplitPayment == true && receiptOrder?.splitPayments != null)
                  ...receiptOrder!.splitPayments!.map((split) {
                    final name = split['payment_method']?.toString().trim() ?? split['method']?.toString().trim() ?? 'Other';
                    final amt = AppConstants.parseDouble(split['amount']);
                    return pw.Padding(
                      padding: const pw.EdgeInsets.only(left: 6, top: 2),
                      child: pw.Text(
                        '• $name: ₹${amt.toStringAsFixed(2)}',
                        style: pw.TextStyle(fontSize: 8.5, color: textDark),
                      ),
                    );
                  }),
                if ((receiptOrder?.pointsRedeemed ?? 0) > 0)
                  pw.Padding(
                    padding: const pw.EdgeInsets.only(top: 3),
                    child: pw.Text(
                      'Points Redeemed: ${receiptOrder!.pointsRedeemed} pts',
                      style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: const PdfColor.fromInt(0xFF1D4ED8)),
                    ),
                  ),
                if ((receiptOrder?.pointsEarned ?? 0) > 0)
                  pw.Padding(
                    padding: const pw.EdgeInsets.only(top: 3),
                    child: pw.Text(
                      'Points Earned: +${receiptOrder!.pointsEarned} pts',
                      style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold, color: darkGreen),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  // ── Items Table ──
  pw.Widget _buildItemsTable(
    List<dynamic> items, {
    bool productWiseTaxPrint = false,
  }) {
    final displayItems = ReceiptData.partitionRawItemsForDisplay(items);
    final headerStyle = pw.TextStyle(
      color: textBlack,
      fontSize: 10,
      fontWeight: pw.FontWeight.bold,
    );

    return pw.Table(
      border: pw.TableBorder.all(color: borderGreen, width: 0.8),
      columnWidths: {
        0: const pw.FlexColumnWidth(5),
        1: const pw.FlexColumnWidth(1.5),
        2: const pw.FlexColumnWidth(2),
        3: const pw.FlexColumnWidth(2),
      },
      children: [
        // Table Header
        pw.TableRow(
          decoration: const pw.BoxDecoration(color: lightGreen),
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: pw.Text('Product Description', style: headerStyle),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              child: pw.Text('Qty', style: headerStyle, textAlign: pw.TextAlign.right),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              child: pw.Text('Unit Price', style: headerStyle, textAlign: pw.TextAlign.right),
            ),
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              child: pw.Text('Total', style: headerStyle, textAlign: pw.TextAlign.right),
            ),
          ],
        ),
        // Item Rows (non-refunded first, then refunded rows below)
        ...displayItems.asMap().entries.map((entry) {
          final i = entry.key;
          final it = entry.value;
          final labelName = it.isRefunded ? '${it.name} (Refunded)' : it.name;
          final qty = it.quantity;
          final unitPrice = qty > 0 ? (it.lineTotal / qty) : 0.0;
          final total = it.lineTotal;
          final subLines = it.rawSubLines;

          final rowColor = i.isEven ? PdfColors.white : bgMuted;
          final itemColor =
              it.isRefunded ? const PdfColor.fromInt(0xFFB45309) : textBlack;
          final cellColor =
              it.isRefunded ? const PdfColor.fromInt(0xFFB45309) : textDark;

          return pw.TableRow(
            decoration: pw.BoxDecoration(color: rowColor),
            children: [
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      labelName,
                      style: pw.TextStyle(
                        fontSize: 10,
                        fontWeight: pw.FontWeight.bold,
                        color: itemColor,
                      ),
                    ),
                    if (subLines.isNotEmpty)
                      ...subLines.map(
                        (sub) => pw.Padding(
                          padding: const pw.EdgeInsets.only(top: 2, left: 6),
                          child: pw.Text(
                            '- $sub',
                            style: const pw.TextStyle(fontSize: 8.5, color: textMuted),
                          ),
                        ),
                      ),
                    if (it.hasNotes)
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(top: 3, left: 6),
                        child: pw.Container(
                          padding: const pw.EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: pw.BoxDecoration(
                            color: const PdfColor.fromInt(0xFFFFFBEB),
                            borderRadius: const pw.BorderRadius.all(
                              pw.Radius.circular(3),
                            ),
                            border: pw.Border.all(
                              color: const PdfColor.fromInt(0xFFFCD34D),
                              width: 0.6,
                            ),
                          ),
                          child: pw.Text(
                            '[Note] ${it.notes!.trim()}',
                            style: pw.TextStyle(
                              fontSize: 8.5,
                              fontWeight: pw.FontWeight.bold,
                              color: const PdfColor.fromInt(0xFF92400E),
                            ),
                          ),
                        ),
                      ),
                    if (productWiseTaxPrint && it.shouldShowProductTax)
                      pw.Padding(
                        padding: const pw.EdgeInsets.only(top: 2, left: 6),
                        child: pw.Text(
                          'Product Tax - Rs. ${it.productTaxAmount.toStringAsFixed(2)}',
                          style: const pw.TextStyle(fontSize: 8.5, color: textDark),
                        ),
                      ),
                  ],
                ),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: pw.Text(
                  'x$qty',
                  style: pw.TextStyle(fontSize: 10, color: cellColor),
                  textAlign: pw.TextAlign.right,
                ),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: pw.Text(
                  'Rs. ${unitPrice.toStringAsFixed(2)}',
                  style: pw.TextStyle(fontSize: 10, color: cellColor),
                  textAlign: pw.TextAlign.right,
                ),
              ),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: pw.Text(
                  'Rs. ${total.toStringAsFixed(2)}',
                  style: pw.TextStyle(
                    fontSize: 10,
                    fontWeight: pw.FontWeight.bold,
                    color: itemColor,
                  ),
                  textAlign: pw.TextAlign.right,
                ),
              ),
            ],
          );
        }),
      ],
    );
  }

  // ── Totals Section ──
  pw.Widget _buildTotalsSection({
    required double subtotal,
    required double discount,
    required double taxAmount,
    required double taxPct,
    required double grandTotal,
    double totalRefunded = 0.0,
    ReceiptOrder? receiptOrder,
    List<ReceiptItem>? fallbackItems,
    bool consolidateProductTax = false,
  }) {
    final netAmount =
        (grandTotal - totalRefunded).clamp(0.0, double.infinity);
    final hasCoupon = receiptOrder != null && receiptOrder.hasCoupon;
    final beforeCoupons = receiptOrder?.beforeGstExpandedCoupons ?? const [];
    final afterCoupons = receiptOrder?.afterGstExpandedCoupons ?? const [];
    final beforeGstTotal = receiptOrder?.beforeGstCouponDiscount ?? 0.0;

    final taxLabel = taxPct > 0 ? 'Tax (${taxPct.toStringAsFixed(1)}%)' : 'Tax';

    final List<pw.Widget> lines = [
      _buildSummaryLine('Subtotal', 'Rs. ${subtotal.toStringAsFixed(2)}'),
    ];

    void appendTaxLines() {
      if (receiptOrder != null) {
        for (final row in receiptOrder.summaryTaxDisplayRows(
          consolidateProductTax: consolidateProductTax,
          fallbackTaxLabel: taxLabel,
          fallbackItems: fallbackItems,
        )) {
          lines.add(pw.SizedBox(height: 4));
          lines.add(
            _buildSummaryLine(
              row.label,
              '+ Rs. ${row.amount.toStringAsFixed(2)}',
            ),
          );
        }
        return;
      }
      if (taxAmount <= 0) return;
      lines.add(pw.SizedBox(height: 4));
      lines.add(
        _buildSummaryLine(taxLabel, '+ Rs. ${taxAmount.toStringAsFixed(2)}'),
      );
    }

    void appendCouponLine(ReceiptCouponEntry entry) {
      final cname = entry.couponName.trim().isNotEmpty
          ? entry.couponName.trim()
          : 'Coupon Discount';
      lines.add(pw.SizedBox(height: 4));
      lines.add(_buildSummaryLine(
        cname,
        '- Rs. ${entry.actualDiscountAmount.toStringAsFixed(2)}',
        valueColor: darkGreen,
      ));
    }

    if (discount > 0) {
      lines.add(pw.SizedBox(height: 4));
      lines.add(_buildSummaryLine(
        'Discount',
        '- Rs. ${discount.toStringAsFixed(2)}',
        isDiscount: true,
      ));
    }

    if (!hasCoupon) {
      appendTaxLines();
    } else {
      for (final c in beforeCoupons) {
        appendCouponLine(c);
      }
      if (discount > 0 || beforeCoupons.isNotEmpty) {
        final taxableSubtotal =
            (subtotal - discount - beforeGstTotal).clamp(0.0, double.infinity);
        lines.add(pw.SizedBox(height: 4));
        lines.add(_buildSummaryLine(
          'Taxable Subtotal',
          'Rs. ${taxableSubtotal.toStringAsFixed(2)}',
        ));
      }
      appendTaxLines();
      if (afterCoupons.isNotEmpty) {
        final totalInclGst =
            ((subtotal - discount - beforeGstTotal).clamp(0.0, double.infinity)) +
                taxAmount;
        lines.add(pw.SizedBox(height: 4));
        lines.add(_buildSummaryLine(
          'Total Incl. GST',
          'Rs. ${totalInclGst.toStringAsFixed(2)}',
        ));
        for (final c in afterCoupons) {
          appendCouponLine(c);
        }
      }
    }

    final hasRo = receiptOrder != null && receiptOrder.hasRoundOff;
    final deliveryFee = receiptOrder?.deliveryFee ?? 0.0;
    if (deliveryFee > 0) {
      lines.add(pw.SizedBox(height: 4));
      lines.add(_buildSummaryLine('Delivery Fee', '+ Rs. ${deliveryFee.toStringAsFixed(2)}'));
    }
    final origTotal = receiptOrder?.effectiveOriginalAmount ?? grandTotal;
    final roAmt = receiptOrder?.roundOffAmount ?? 0.0;
    final roType = receiptOrder?.effectiveRoundOffType ?? (roAmt > 0 ? 'Round Up' : 'Round Down');
    final payableTotal = receiptOrder?.effectivePayableAmount ?? grandTotal;

    if (hasRo) {
      lines.add(pw.SizedBox(height: 4));
      lines.add(_buildSummaryLine('Total', 'Rs. ${origTotal.toStringAsFixed(2)}'));
      lines.add(pw.SizedBox(height: 4));
      lines.add(_buildSummaryLine(
        'Round-Off ($roType)',
        '${roAmt > 0 ? '+ ' : '- '}Rs. ${roAmt.abs().toStringAsFixed(2)}',
        valueColor: roAmt > 0 ? darkGreen : const PdfColor.fromInt(0xFFDC2626),
      ));
    }

    return pw.Align(
      alignment: pw.Alignment.centerRight,
      child: pw.Container(
        width: 265,
        padding: const pw.EdgeInsets.all(12),
        decoration: pw.BoxDecoration(
          color: bgMuted,
          borderRadius: pw.BorderRadius.circular(8),
          border: pw.Border.all(color: borderGreen, width: 0.8),
        ),
        child: pw.Column(
          children: [
            ...lines,
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 6),
              child: pw.Divider(color: borderGreen, thickness: 1),
            ),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  hasRo ? 'Payable Amount:' : 'Grand Total:',
                  style: pw.TextStyle(
                    fontSize: 12,
                    fontWeight: pw.FontWeight.bold,
                    color: textBlack,
                  ),
                ),
                pw.Text(
                  'Rs. ${(hasRo ? payableTotal : grandTotal).toStringAsFixed(2)}',
                  style: pw.TextStyle(
                    fontSize: 14,
                    fontWeight: pw.FontWeight.bold,
                    color: darkGreen,
                  ),
                ),
              ],
            ),
            if (totalRefunded > 0) ...[
              pw.SizedBox(height: 4),
              _buildSummaryLine(
                'Refunded Amount',
                '- Rs. ${totalRefunded.toStringAsFixed(2)}',
                valueColor: const PdfColor.fromInt(0xFFB45309),
              ),
              pw.SizedBox(height: 4),
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text(
                    'Net Amount:',
                    style: pw.TextStyle(
                      fontSize: 11,
                      fontWeight: pw.FontWeight.bold,
                      color: textBlack,
                    ),
                  ),
                  pw.Text(
                    'Rs. ${netAmount.toStringAsFixed(2)}',
                    style: pw.TextStyle(
                      fontSize: 12,
                      fontWeight: pw.FontWeight.bold,
                      color: textBlack,
                    ),
                  ),
                ],
              ),
              if (receiptOrder != null && receiptOrder.hasProportionalRefundDetails) ...[
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(vertical: 4),
                  child: pw.Divider(color: borderGreen, thickness: 0.6),
                ),
                pw.Align(
                  alignment: pw.Alignment.centerLeft,
                  child: pw.Text(
                    'Remaining After Refund:',
                    style: pw.TextStyle(
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                      color: textMuted,
                    ),
                  ),
                ),
                pw.SizedBox(height: 3),
                _buildSummaryLine(
                  'Rem. Subtotal',
                  'Rs. ${receiptOrder.remainingSummary.subtotal.toStringAsFixed(2)}',
                ),
                if (discount > 0) ...[
                  pw.SizedBox(height: 2),
                  _buildSummaryLine(
                    'Rem. Discount',
                    '- Rs. ${receiptOrder.remainingSummary.discountAmount.toStringAsFixed(2)}',
                    isDiscount: true,
                  ),
                ],
                if (receiptOrder.remainingSummary.couponAmount > 0 &&
                    receiptOrder.hasBeforeGstCoupon) ...[
                  pw.SizedBox(height: 2),
                  _buildSummaryLine(
                    'Rem. Coupon',
                    '- Rs. ${RefundCalculator.splitCouponAmountProportional(receiptOrder.remainingSummary.couponAmount, receiptOrder.beforeGstCouponDiscount, receiptOrder.afterGstCouponDiscount, receiptOrder.couponDeductionMode ?? 'after_gst').beforeGst.toStringAsFixed(2)}',
                    valueColor: darkGreen,
                  ),
                ],
                for (final row in receiptOrder.remainingSummaryTaxDisplayRows(
                  consolidateProductTax: consolidateProductTax,
                )) ...[
                  pw.SizedBox(height: 2),
                  _buildSummaryLine(
                    row.label,
                    '+ Rs. ${row.amount.toStringAsFixed(2)}',
                  ),
                ],
                if (receiptOrder.remainingSummary.couponAmount > 0 &&
                    receiptOrder.hasAfterGstCoupon) ...[
                  pw.SizedBox(height: 2),
                  _buildSummaryLine(
                    'Rem. Coupon',
                    '- Rs. ${RefundCalculator.splitCouponAmountProportional(receiptOrder.remainingSummary.couponAmount, receiptOrder.beforeGstCouponDiscount, receiptOrder.afterGstCouponDiscount, receiptOrder.couponDeductionMode ?? 'after_gst').afterGst.toStringAsFixed(2)}',
                    valueColor: darkGreen,
                  ),
                ],
                if (receiptOrder.remainingSummary.hasRoundOff ||
                    (hasRo && receiptOrder.remainingSummary.payableAmount > 0)) ...[
                  pw.SizedBox(height: 2),
                  _buildSummaryLine(
                    'Rem. Total',
                    'Rs. ${receiptOrder.remainingSummary.originalAmount.toStringAsFixed(2)}',
                  ),
                  pw.SizedBox(height: 2),
                  _buildSummaryLine(
                    'Rem. Round-Off ($roType)',
                    receiptOrder.remainingSummary.roundOffAmount == 0
                        ? 'Rs. 0.00'
                        : '${receiptOrder.remainingSummary.roundOffAmount > 0 ? '+ ' : '- '}Rs. ${receiptOrder.remainingSummary.roundOffAmount.abs().toStringAsFixed(2)}',
                    valueColor: receiptOrder.remainingSummary.roundOffAmount > 0
                        ? darkGreen
                        : (receiptOrder.remainingSummary.roundOffAmount < 0
                            ? const PdfColor.fromInt(0xFFDC2626)
                            : null),
                  ),
                  pw.SizedBox(height: 2),
                  _buildSummaryLine(
                    'Rem. Payable Amount',
                    'Rs. ${receiptOrder.remainingSummary.payableAmount.toStringAsFixed(2)}',
                    valueColor: darkGreen,
                  ),
                ] else ...[
                  pw.SizedBox(height: 2),
                  _buildSummaryLine(
                    'Rem. Final Total',
                    'Rs. ${receiptOrder.remainingSummary.finalTotal.toStringAsFixed(2)}',
                    valueColor: darkGreen,
                  ),
                ],
              ],
              if (receiptOrder != null &&
                  receiptOrder.refundDestinationTotals.isNotEmpty) ...[
                if (receiptOrder.hasProportionalRefundDetails)
                  pw.Padding(
                    padding: const pw.EdgeInsets.symmetric(vertical: 4),
                    child: pw.Divider(color: borderGreen, thickness: 0.6),
                  )
                else
                  pw.SizedBox(height: 5),
                pw.Align(
                  alignment: pw.Alignment.centerLeft,
                  child: pw.Text(
                    'Refund Details:',
                    style: pw.TextStyle(
                      fontSize: 9,
                      fontWeight: pw.FontWeight.bold,
                      color: textMuted,
                    ),
                  ),
                ),
                for (final d in receiptOrder.refundDestinationTotals)
                  if (AppConstants.parseDouble(d['amount']) > 0) ...[
                    pw.SizedBox(height: 2),
                    _buildSummaryLine(
                      '${d['refund_method']} Refund',
                      'Rs. ${AppConstants.parseDouble(d['amount']).toStringAsFixed(2)}',
                    ),
                  ],
                pw.SizedBox(height: 2),
                _buildSummaryLine(
                  'Total Refunded',
                  'Rs. ${totalRefunded.toStringAsFixed(2)}',
                  valueColor: const PdfColor.fromInt(0xFFB45309),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  pw.Widget _buildSummaryLine(
    String label,
    String value, {
    bool isDiscount = false,
    PdfColor? valueColor,
  }) {
    return pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(
          label,
          style: const pw.TextStyle(fontSize: 10, color: textDark),
        ),
        pw.Text(
          value,
          style: pw.TextStyle(
            fontSize: 10,
            fontWeight: pw.FontWeight.bold,
            color: valueColor ??
                (isDiscount ? const PdfColor.fromInt(0xFFEF4444) : textBlack),
          ),
        ),
      ],
    );
  }

  // ── Footer ──
  pw.Widget _buildFooter() {
    return pw.Container(
      padding: const pw.EdgeInsets.only(top: 12),
      decoration: const pw.BoxDecoration(
        border: pw.Border(top: pw.BorderSide(color: borderGreen, width: 1)),
      ),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(
            'Thank you for your business! | Generated by IQ POS',
            style: const pw.TextStyle(fontSize: 9, color: textMuted),
          ),
          pw.Text(
            'www.iqpos.com',
            style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold, color: darkGreen),
          ),
        ],
      ),
    );
  }

  static String _formatDate(String isoString) {
    try {
      final dt = DateTime.parse(isoString).toLocal();
      return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} '
          '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return isoString;
    }
  }
}
