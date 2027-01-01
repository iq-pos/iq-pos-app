import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../constants/app_constants.dart';
import '../data/order_sqlite.dart';
import '../models/printer_settings_model.dart';
import '../models/receipt_model.dart';
import '../models/receipt_routing_model.dart';
import '../models/tax_model.dart';
import '../printing/esc_pos.dart';
import '../utils/kitchen_delta.dart';
import '../utils/refund_calculator.dart';
import '../widgets/receipt_preview_dialog.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'business_module_service.dart';
import 'order_service.dart';
import 'print_gate.dart';
import 'printer_service.dart';
import 'receipt_auto_print.dart';
import 'settings_service.dart';
import 'terminal_service.dart';

/// What one Kitchen In press actually did.
///
/// Distinguishes the three quiet outcomes a caller must not report as success:
/// nothing was outstanding, this device does not print, and no printer takes
/// kitchen tickets. Each is the system working, and each would be a lie if the
/// screen said "sent to the kitchen".
class KitchenDeltaResult {
  /// True only when paper came out for everything that was claimed.
  final bool printed;

  /// How many added and cancelled lines the press covered.
  final int newCount;
  final int voidCount;

  /// The voided lines claimed and processed in this batch.
  final List<KitchenLine> voidItems;

  /// Why nothing printed, when something should have.
  final String? error;

  /// Set when this device is not the terminal that owns the printers.
  final bool skippedNotPrimary;

  /// Set when no enabled printer is configured to take kitchen tickets.
  final bool skippedNoPrinter;

  const KitchenDeltaResult({
    required this.printed,
    this.newCount = 0,
    this.voidCount = 0,
    this.voidItems = const [],
    this.error,
    this.skippedNotPrimary = false,
    this.skippedNoPrinter = false,
  });

  const KitchenDeltaResult.nothingPending()
      : printed = false,
        newCount = 0,
        voidCount = 0,
        voidItems = const [],
        error = null,
        skippedNotPrimary = false,
        skippedNoPrinter = false;

  const KitchenDeltaResult.notThisTerminal()
      : printed = false,
        newCount = 0,
        voidCount = 0,
        voidItems = const [],
        error = null,
        skippedNotPrimary = true,
        skippedNoPrinter = false;

  const KitchenDeltaResult.noPrinter()
      : printed = false,
        newCount = 0,
        voidCount = 0,
        voidItems = const [],
        error = null,
        skippedNotPrimary = false,
        skippedNoPrinter = true;

  /// Whether this press covered anything at all.
  bool get hadWork => newCount > 0 || voidCount > 0;

  /// Whether the press was skipped rather than attempted.
  bool get skipped => skippedNotPrimary || skippedNoPrinter;
}

/// Resolved store header branding & paper width shared identically between
/// on-screen report previews and ESC/POS thermal prints.
class ReportHeaderInfo {
  final String businessName;
  final String? address;
  final String? addrLine1;
  final String? addrLine2;
  final String? phoneNumber;
  final String paperSize;
  final Uint8List? logoBytes;

  const ReportHeaderInfo({
    required this.businessName,
    this.address,
    this.addrLine1,
    this.addrLine2,
    this.phoneNumber,
    this.paperSize = PaperSize.mm80,
    this.logoBytes,
  });
}

// ══════════════════════════════════════════════════════
//  RECEIPT SERVICE
//
//  Bridges a backend order row and the ESC/POS printing stack. Mirrors the
//  `handlePrint` helpers in `pages/OrderHistory.jsx` / `pages/Orders.jsx`:
//  collect the full order, map it to the receipt shape, then show the preview
//  which fires the print job.
// ══════════════════════════════════════════════════════

class ReceiptService {
  ReceiptService._();

  /// Pulls the complete order record so nothing the JavaScript receipt prints
  /// is missing: subtotal, discount, tax amount, tax percentage, grand total,
  /// created_at and the full item list with combo / modifier sub-lines.
  ///
  /// Falls back to the row already in hand when the detail endpoint is not
  /// available, and never lets a null detail field erase a known list value.
  static Future<Map<String, dynamic>> fetchFullOrder(
      Map<String, dynamic> row) async {
    final id = AppConstants.parseInt(row['id']);
    if (id == 0) return row;

    final res = await OrderService.instance.getOrderById(id);
    if (res['success'] != true) return row;

    Map<String, dynamic>? detail;
    if (res['order'] is Map) {
      detail = Map<String, dynamic>.from(res['order'] as Map);
    } else if (res['data'] is Map) {
      detail = Map<String, dynamic>.from(res['data'] as Map);
    }
    if (detail == null) return row;

    final merged = Map<String, dynamic>.from(row);
    detail.forEach((key, value) {
      if (value != null) merged[key] = value;
    });

    // An empty item list from the detail endpoint must not drop the items the
    // list endpoint already returned.
    final detailItems = detail['items'];
    if (detailItems is! List || detailItems.isEmpty) {
      if (row['items'] is List && (row['items'] as List).isNotEmpty) {
        merged['items'] = row['items'];
      }
    }
    return merged;
  }

  /// Builds the receipt payload for an order row and shows the preview, which
  /// sends the job to the printer the Order Receipt role names.
  ///
  /// Silently does nothing on a Sub terminal. Printing belongs to the Primary
  /// station: it owns the receipt and kitchen printers, and a Sub terminal that
  /// printed too would put a second copy of every ticket in the kitchen. The
  /// check lives here rather than on each button so no future call site can
  /// forget it — [canPrintHere] is what the UI uses to hide those buttons.
  ///
  /// Does nothing when the Order Receipt role is off either, and does not open
  /// the preview: a modal whose only button prints nothing is worse than no
  /// modal. The kitchen ticket is unaffected — the two roles are configured
  /// separately, and a site running "kitchen only" is an ordinary setup.
  static Future<void> printOrderReceipt({
    required BuildContext context,
    required Map<String, dynamic> order,
    String? businessName,
  }) async {
    // Bail before the detail fetch — a terminal with no active selection has no use for the round
    // trip. showReceiptPreview enforces the same rule for callers that build
    // their receipt themselves and never come through here.
    if (!PrintGate.allowed) {
      return;
    }

    // Mark the order as printed so ReceiptAutoPrint does not re-print when the
    // backend order.updated event arrives.
    final orderId = AppConstants.parseInt(order['id']);
    if (orderId != 0) {
      ReceiptAutoPrint.instance.markAsPrinted(orderId);
    }

    if (!TerminalService.instance.isCurrentTerminalReceiptPrintEnabled()) {
      return;
    }

    if (!await PrinterService.instance.isRoleActive(ReceiptRole.orderReceipt)) {
      return;
    }
    if (!context.mounted) return;

    final full = await fetchFullOrder(order);
    final resolvedName = businessName ?? await resolveBusinessName();
    if (!context.mounted) return;

    await showReceiptPreview(
      context: context,
      order: ReceiptOrder.fromOrderMap(full),
      items: ReceiptData.itemsFromOrderMap(full),
      businessName: resolvedName,
    );
  }

  /// Builds a Refund Credit Note receipt payload and shows the preview dialog.
  static Future<void> printRefundReceipt(
    BuildContext context, {
    required Map<String, dynamic> refundData,
    String? businessName,
  }) async {
    if (!PrintGate.allowed) return;

    if (!await PrinterService.instance.isRoleActive(ReceiptRole.orderReceipt)) {
      return;
    }
    if (!context.mounted) return;

    final resolvedName = businessName ?? await resolveBusinessName();
    if (!context.mounted) return;

    final refundNum = refundData['refund_number'] as String? ?? 'RFND-0000';
    final orderNum  = refundData['order_number'] as String? ?? '';
    final reason    = refundData['refund_reason'] as String? ?? 'Refund';
    final payMethod = refundData['refund_payment_method'] as String? ?? 'Cash';
    final total     = AppConstants.parseDouble(refundData['refund_total_amount']);
    final subtotal  = AppConstants.parseDouble(refundData['refund_subtotal']);
    final discount  = AppConstants.parseDouble(refundData['refund_discount_amount']);
    final couponDisc = AppConstants.parseDouble(refundData['refund_coupon_amount']);
    final taxAmount = AppConstants.parseDouble(refundData['refund_tax_amount']);
    final refundRoundOff = AppConstants.parseDouble(refundData['refund_round_off_amount']);
    final hasRefundRoundOff = refundRoundOff.abs() > 0.0001;
    final refundOriginalAmt = hasRefundRoundOff
        ? RefundCalculator.round2((total - refundRoundOff).clamp(0.0, double.infinity))
        : total;
    final roundOffType = refundData['round_off_type'] as String? ??
        (refundData['original_summary'] is Map
            ? (refundData['original_summary'] as Map)['round_off_type'] as String?
            : null);
    final taxPct    = refundData['tax_percentage'] != null
        ? AppConstants.parseDouble(refundData['tax_percentage'])
        : null;
    final couponCode = refundData['coupon_code'] as String?;
    final couponName = refundData['coupon_name'] as String?;
    final couponType = refundData['coupon_type'] as String?;
    final couponMode = refundData['coupon_deduction_mode'] as String?;
    final refundTaxBreakdown = OrderTaxBreakdownItem.parseList(
      refundData['refund_tax_breakdown'] ?? refundData['tax_breakdown'],
    );

    final itemsList = refundData['items'] as List<dynamic>? ?? [];
    final receiptItems = <ReceiptItem>[];

    for (var i = 0; i < itemsList.length; i++) {
      final it = itemsList[i] as Map<String, dynamic>;
      final name = it['product_name'] as String? ?? 'Item';
      final qty  = AppConstants.parseInt(it['refund_quantity'], 1);
      final lineTot = AppConstants.parseDouble(it['item_net_refund']);
      final pId = it['product_id'] != null ? AppConstants.parseInt(it['product_id'], 0) : 0;
      final cId = it['category_id'] != null ? AppConstants.parseInt(it['category_id'], 0) : 0;
      receiptItems.add(
        ReceiptItem(
          cartItemId: i + 1,
          productId: pId > 0 ? pId : null,
          categoryId: cId > 0 ? cId : null,
          name: '$name (REFUND)',
          quantity: qty,
          lineTotal: lineTot,
        ),
      );
    }

    final refundDestinations = RefundCalculator.parseRefundDestinationTotals(refundData);

    final refundOrder = ReceiptOrder(
      orderNumber: '$refundNum (Order #$orderNum)',
      status: 'REFUNDED ($payMethod)',
      subtotal: subtotal,
      discount: discount,
      taxAmount: taxAmount,
      taxPercentage: taxPct,
      taxBreakdown: refundTaxBreakdown,
      total: total,
      refundDestinationTotals: refundDestinations,
      originalAmount: hasRefundRoundOff ? refundOriginalAmt : null,
      roundOffAmount: hasRefundRoundOff ? refundRoundOff : 0.0,
      payableAmount: total,
      roundOffType: roundOffType,
      createdAt: DateTime.now(),
      customerName: 'Reason: $reason',
      paymentMethod: payMethod,
      couponName: couponName,
      couponCode: couponCode,
      couponType: couponType,
      couponDiscount: couponDisc,
      couponDeductionMode: couponMode,
    );

    await showReceiptPreview(
      context: context,
      order: refundOrder,
      items: receiptItems,
      businessName: '$resolvedName [REFUND RECEIPT]',
    );
  }

  /// Prints an order's kitchen copy, exactly once across the whole system.
  ///
  /// Every route to a kitchen printer comes through here — auto-print when an
  /// order arrives from a sub terminal, Kitchen In on the Dine-In screen,
  /// Kitchen In on a board, and Complete pressed without any of those. Each
  /// asks the server to claim the print first, and only the winner prints, so
  /// the pass ends up with one ticket no matter how many of those fire.
  ///
  /// Unlike [printOrderReceipt] there is no preview dialog: nobody proofreads a
  /// kitchen ticket, and a modal between Kitchen In and the next order is
  /// friction the pass does not need.
  ///
  /// Returns null when nothing was printed, which is the ordinary case rather
  /// than a fault — this is a Sub terminal, no printer takes kitchen tickets,
  /// or the copy was already printed. Callers use that to stay quiet instead of
  /// reporting a success that never happened.
  static Future<PrintResult?> printKitchenTicket({
    required Map<String, dynamic> order,
    String? businessName,
    Future<void> Function(int batchId)? onBatchClaimed,
  }) =>
      _dispatchKitchenTicket(
        order: order,
        businessName: businessName,
        requireServerClaim: true,
        onBatchClaimed: onBatchClaimed,
      );

  /// Reprints a kitchen ticket directly (for Sales History manual reprints),
  /// bypassing the one-shot [OrderService.claimKitchenPrint] gate while still
  /// honoring [PrintGate] and kitchen printer/group routing.
  static Future<PrintResult?> reprintKitchenTicket({
    required Map<String, dynamic> order,
    String? businessName,
  }) =>
      _dispatchKitchenTicket(
        order: order,
        businessName: businessName,
        requireServerClaim: false,
      );

  static Future<PrintResult?> _dispatchKitchenTicket({
    required Map<String, dynamic> order,
    String? businessName,
    required bool requireServerClaim,
    Future<void> Function(int batchId)? onBatchClaimed,
  }) async {
    if (!PrintGate.allowed) return null;

    if (!TerminalService.instance.isCurrentTerminalReceiptPrintEnabled()) {
      return null;
    }

    final orderId = AppConstants.parseInt(order['id']);
    if (requireServerClaim && orderId == 0) return null;

    // Checked before claiming: a site with no printer taking kitchen tickets
    // must not consume the claim, or the first terminal to see the order would
    // permanently mark it printed and a later Kitchen In — after someone
    // switches a printer back on — would produce nothing.
    final hasKitchen = await PrinterService.instance.hasKitchenPrinter();
    if (!hasKitchen) {
      if (await PrinterService.instance.hasActiveUsbLabelPrinter()) {
        final full = await fetchFullOrder(order);
        final allItems = ReceiptData.itemsFromOrderMap(full);
        final eligibleItems =
            allItems.where(PrinterService.isReceiptItemLabelEnabled).toList();
        if (eligibleItems.isEmpty) {
          return null;
        }
        final resolvedName = businessName ?? await resolveBusinessName();
        return PrinterService.instance.printProductLabels(
          ReceiptData(
            businessName: resolvedName,
            order: ReceiptOrder.fromOrderMap(full),
            items: eligibleItems,
            paperSize: PaperSize.mm80,
            document: PrintDocument.receipt,
          ),
        );
      }
      return null;
    }

    final isOfflineOrder = AppModeController.instance.isOfflineMode || orderId < 0;
    int? claimedBatchId;
    if (requireServerClaim && isOfflineOrder) {
      final cached = await OrderSqlite.instance.getOrderById(orderId);
      if (cached != null && cached['kitchen_already_printed'] == true) {
        return null;
      }
    } else if (requireServerClaim) {
      final claim = await OrderService.instance.claimKitchenPrintTwoPhase(orderId);
      if (!claim.claimed) {
        return null;
      }
      claimedBatchId = claim.batchId;
      if (claimedBatchId != null) {
        await onBatchClaimed?.call(claimedBatchId);
      }
    }

    var printed = false;
    PrintResult? printRes;
    try {
      final full = await fetchFullOrder(order);
      final resolvedName = businessName ?? await resolveBusinessName();

      printRes = await PrinterService.instance.printKitchenReceipt(
        ReceiptData(
          businessName: resolvedName,
          order: ReceiptOrder.fromOrderMap(full),
          items: ReceiptData.itemsFromOrderMap(full),
          // A placeholder: the ticket goes to every printer set to take one, and
          // each stamps its own width on the way out (sendReceiptToPrinter).
          // Naming one printer's paper size here would be wrong the moment a
          // second printer with a different roll is switched on.
          paperSize: PaperSize.mm80,
          document: PrintDocument.kitchenTicket,
        ),
      );
      printed = printRes.success;
    } finally {
      if (claimedBatchId != null) {
        // Settle two-phase Quick Sale claim: marks 'Printed' on success or
        // 'Abandoned' on failure so retries / restarts never lose the ticket.
        await OrderService.instance
            .settleKitchenBatch(orderId, claimedBatchId, printed: printed);
      }
    }
    if (isOfflineOrder && printed && orderId != 0) {
      await OrderSqlite.instance.markKitchenAlreadyPrinted(orderId);
    }
    return printRes;
  }

  /// Prints everything an order still owes the kitchen, and nothing it does not.
  ///
  /// This is Kitchen In for a Dine-In table, where the party keeps ordering and
  /// the kitchen must hear each round exactly once. The server works out what
  /// is outstanding and hands back a claimed batch; this prints it and reports
  /// back whether the paper came out. Only a `printed: true` settle advances
  /// what the kitchen is considered to know, so a printer that is off, jammed
  /// or unreachable costs an attempt rather than a round of food.
  ///
  /// Up to two tickets come out of one press. Added dishes and cancelled ones
  /// never share paper: they carry the same dish names and mean opposite
  /// things, and a line cook reading half a ticket has to be able to tell which
  /// they are holding.
  ///
  /// Returns a [KitchenDeltaResult] describing what happened. `nothingPending`
  /// is the ordinary answer to a second press with no edits in between, not a
  /// fault — the caller uses it to stay quiet rather than claim a success.
  static Future<KitchenDeltaResult> printKitchenDelta({
    required Map<String, dynamic> order,
    String? businessName,
    Future<void> Function(int batchId)? onBatchClaimed,
  }) async {
    final orderId = AppConstants.parseInt(order['id']);
    if (orderId == 0) return const KitchenDeltaResult.nothingPending();

    if (!PrintGate.allowed) return const KitchenDeltaResult.notThisTerminal();

    if (!TerminalService.instance.isCurrentTerminalReceiptPrintEnabled()) {
      return const KitchenDeltaResult.notThisTerminal();
    }

    if (!await PrinterService.instance.hasKitchenPrinter()) {
      if (await PrinterService.instance.hasActiveUsbLabelPrinter()) {
        final full = await fetchFullOrder(order);
        final allItems = ReceiptData.itemsFromOrderMap(full);
        final eligibleItems =
            allItems.where(PrinterService.isReceiptItemLabelEnabled).toList();
        if (eligibleItems.isEmpty) {
          return const KitchenDeltaResult.nothingPending();
        }
        final resolvedName = businessName ?? await resolveBusinessName();
        final labelRes = await PrinterService.instance.printProductLabels(
          ReceiptData(
            businessName: resolvedName,
            order: ReceiptOrder.fromOrderMap(full),
            items: eligibleItems,
            paperSize: PaperSize.mm80,
            document: PrintDocument.receipt,
          ),
        );
        final actuallyPrinted =
            labelRes.success && labelRes.printerName != 'Already labeled';
        return KitchenDeltaResult(
          printed: actuallyPrinted,
          newCount: actuallyPrinted ? eligibleItems.length : 0,
          error: labelRes.error,
        );
      }
      return const KitchenDeltaResult.noPrinter();
    }

    final isOfflineOrder = AppModeController.instance.isOfflineMode || orderId < 0;
    if (isOfflineOrder) {
      final full = await fetchFullOrder(order);
      final delta = OrderService.computeOfflineKitchenDelta(full);
      if (delta.isEmpty) {
        return const KitchenDeltaResult.nothingPending();
      }
      var printed = false;
      String? error;
      try {
        final resolvedName = businessName ?? await resolveBusinessName();
        final result = await PrinterService.instance.printKitchenReceipt(
          ReceiptData(
            businessName: resolvedName,
            order: ReceiptOrder.fromOrderMap(full),
            items: _kitchenLinesToReceiptItems(delta.newItems),
            voidedItems: _kitchenLinesToReceiptItems(delta.voidItems),
            kitchenAmendment:
                !delta.isFirstSend || delta.voidItems.isNotEmpty,
            paperSize: PaperSize.mm80,
            document: PrintDocument.kitchenTicket,
          ),
          isIncrementalDelta: true,
        );
        printed = result.success;
        if (!result.success) error = result.error;
      } catch (err) {
        printed = false;
        error = err.toString();
      }
      if (printed) {
        final sentMaps = <Map<String, dynamic>>[];
        final rawItems = full['items'];
        if (rawItems is List) {
          for (final entry in rawItems) {
            if (entry is! Map) continue;
            final line = KitchenLine.fromJson(Map<String, dynamic>.from(entry));
            sentMaps.add({
              'item_key': line.itemKey,
              'product_id': line.productId,
              'category_id': line.categoryId,
              'product_name': line.productName,
              'price': line.price,
              'quantity': line.quantity,
            });
          }
        }
        final voidMaps = <Map<String, dynamic>>[];
        if (full['void_items'] is List) {
          for (final v in (full['void_items'] as List)) {
            if (v is Map) voidMaps.add(Map<String, dynamic>.from(v));
          }
        }
        for (final vl in delta.voidItems) {
          voidMaps.add({
            'item_key': vl.itemKey,
            'product_id': vl.productId,
            'category_id': vl.categoryId,
            'product_name': vl.productName,
            'price': vl.price,
            'quantity': vl.quantity,
          });
        }
        await OrderSqlite.instance.updateOrderKitchenState(
          orderId,
          kitchenSentItems: sentMaps,
          voidItems: voidMaps,
        );
      }
      return KitchenDeltaResult(
        printed: printed,
        newCount: delta.newItems.length,
        voidCount: delta.voidItems.length,
        voidItems: delta.voidItems,
        error: error,
      );
    }

    final batch = await OrderService.instance.claimKitchenBatch(orderId);
    if (batch == null) return const KitchenDeltaResult.nothingPending();
    await onBatchClaimed?.call(batch.batchId);

    if (batch.delta.isEmpty) {
      await OrderService.instance
          .settleKitchenBatch(orderId, batch.batchId, printed: true);
      return const KitchenDeltaResult.nothingPending();
    }

    var printed = false;
    String? error;

    try {
      final full = await fetchFullOrder(order);
      final resolvedName = businessName ?? await resolveBusinessName();

      // One ticket, two sections. The additions and the cancellations belong on
      // the same piece of paper: they are opposite instructions carrying the
      // same dish names, and on two tickets one can be picked up without the
      // other. Each section prints only when it has lines.
      final result = await PrinterService.instance.printKitchenReceipt(
        ReceiptData(
          businessName: resolvedName,
          order: ReceiptOrder.fromOrderMap(full),
          items: _kitchenLinesToReceiptItems(batch.delta.newItems),
          voidedItems: _kitchenLinesToReceiptItems(batch.delta.voidItems),
          // A first ticket is the whole order, not an amendment, so it prints
          // with no headings — exactly the paper the pass has always been
          // handed. An amendment includes any batch with voided items.
          kitchenAmendment:
              !batch.delta.isFirstSend || batch.delta.voidItems.isNotEmpty,
          // Each printer stamps its own roll width on the way out, so naming
          // one here would be wrong as soon as a second one is switched on.
          paperSize: PaperSize.mm80,
          document: PrintDocument.kitchenTicket,
        ),
        isIncrementalDelta: true,
      );

      printed = result.success;
      if (!result.success) error = result.error;
    } catch (err) {
      printed = false;
      error ??= err.toString();
    } finally {
      // Settled in a finally: a claim this terminal walks away from blocks
      // every other terminal's Kitchen In on this order until it ages out.
      await OrderService.instance
          .settleKitchenBatch(orderId, batch.batchId, printed: printed);
    }

    return KitchenDeltaResult(
      printed: printed,
      newCount: batch.delta.newItems.length,
      voidCount: batch.delta.voidItems.length,
      voidItems: batch.delta.voidItems,
      error: error,
    );
  }

  /// Maps kitchen delta lines onto printable receipt lines.
  ///
  /// The combo / modifier sub-lines travel inside `product_name` exactly as
  /// they do on an order row, so this reuses the same splitter the receipt
  /// uses and the amended ticket renders identically to the first one.
  static List<ReceiptItem> _kitchenLinesToReceiptItems(List<KitchenLine> lines) {
    final out = <ReceiptItem>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      out.add(ReceiptItem.fromOrderItem({
        'id': i,
        'product_id': line.productId,
        'category_id': line.categoryId,
        'product_name': line.productName,
        if (line.notes != null && line.notes!.trim().isNotEmpty)
          'notes': line.notes!.trim(),
        'quantity': line.quantity,
        'price': line.price,
      }, i));
    }
    return out;
  }

  /// Whether this device is the Primary terminal and may print.
  ///
  /// Read it before offering a print action so the button is hidden rather
  /// than shown and then refused.
  static bool get canPrintHere => PrintGate.allowed;

  /// The logged-in company name, used when no printer defines its own
  /// business name (same fallback chain as `currentUser?.businessName`).
  static Future<String?> resolveBusinessName() async {
    final user = await AuthService.instance.getStoredUser();
    return user?.companyName;
  }

  /// Prints a kitchen VOID ticket for the active products of a voided order,
  /// routing to each kitchen printer according to its configured Printer Group.
  ///
  /// Identified products from the latest Kitchen In are sent as voided items
  /// under the standard kitchen ticket layout with the *** VOID *** section.
  static Future<PrintResult?> printKitchenVoidTicket({
    required Map<String, dynamic> order,
    required List<ReceiptItem> voidedItems,
    String? businessName,
  }) async {
    if (voidedItems.isEmpty) return null;
    if (!canPrintHere) return null;

    if (!await PrinterService.instance.hasKitchenPrinter()) {
      return null;
    }

    try {
      final full = await fetchFullOrder(order);
      final resolvedName = businessName ?? await resolveBusinessName();

      final receiptData = ReceiptData(
        businessName: resolvedName,
        order: ReceiptOrder.fromOrderMap(full),
        items: const [],
        voidedItems: voidedItems,
        kitchenAmendment: true,
        paperSize: PaperSize.mm80,
        document: PrintDocument.kitchenTicket,
      );

      return await PrinterService.instance.printKitchenReceipt(receiptData);
    } catch (e) {
      debugPrint('ReceiptService.printKitchenVoidTicket error: $e');
      return PrintResult(success: false, error: e.toString());
    }
  }

  /// Prints a VOID ticket when an order is voided in Dine-In or Quick Sale.
  ///
  /// Takes the list of items being removed, builds the void ticket payload,
  /// and sends it to the configured printers via [PrinterService.printVoidReceipt].
  static Future<PrintResult?> printVoidOrder({
    required String orderNumber,
    required String orderType,
    required List<ReceiptItem> voidedItems,
    String? tableName,
    String? customerName,
    String? customerPhone,
    String? businessName,
  }) async {
    if (voidedItems.isEmpty) return null;
    if (!PrintGate.allowed) return null;

    if (!TerminalService.instance.isCurrentTerminalReceiptPrintEnabled()) {
      return null;
    }

    try {
      final terminal = TerminalService.instance.current;
      final resolvedName = businessName ?? await resolveBusinessName();

      final receiptData = ReceiptData(
        businessName: resolvedName,
        order: ReceiptOrder(
          orderNumber: orderNumber,
          status: 'Cancelled',
          orderType: orderType,
          tableName: tableName,
          customerName: customerName,
          customerPhone: customerPhone,
          terminalName: terminal?.terminalName,
          createdAt: DateTime.now(),
        ),
        items: voidedItems,
        voidedItems: voidedItems,
        document: PrintDocument.voidTicket,
        paperSize: PaperSize.mm80,
      );

      return await PrinterService.instance.printVoidReceipt(receiptData);
    } catch (e) {
      debugPrint('ReceiptService.printVoidOrder error: $e');
      return PrintResult(success: false, error: e.toString());
    }
  }

  // ══════════════════════════════════════════════════════
  //  CASH DRAWER & CASH FLOAT THERMAL PRINTING
  // ══════════════════════════════════════════════════════

  /// Sends the ESC/POS cash drawer kick pulse to open the physical cash drawer.
  /// Allowed on the Primary Terminal only.
  static Future<bool> openCashDrawer() async {
    if (!canPrintHere) return false;
    try {
      final kickBytes = buildCashDrawerKick();
      final res = await PrinterService.instance.sendRawBytes(kickBytes);
      return res.success;
    } catch (e) {
      debugPrint('openCashDrawer error: $e');
      return false;
    }
  }

  /// Prints an authorization slip for Cash In, Cash Out, or Safe Drop.
  static Future<bool> printCashMovementSlip({
    required String slipType,
    required String shiftNumber,
    required String terminalName,
    required String cashierName,
    required double amount,
    required String reason,
    String? notes,
    DateTime? timestamp,
  }) async {
    if (!canPrintHere) return false;
    try {
      final bizName = await resolveBusinessName() ?? 'IQ Restaurant POS';
      final printers = await PrinterService.instance.printersForRole(ReceiptRole.orderReceipt);
      final primaryPrinter = printers.isNotEmpty ? printers.first : null;

      final slipBytes = buildCashMovementSlip(
        businessName: bizName,
        addrLine1: primaryPrinter?.addrLine1,
        phoneNumber: primaryPrinter?.phoneNumber,
        slipType: slipType,
        shiftNumber: shiftNumber,
        terminalName: terminalName,
        cashierName: cashierName,
        amount: amount,
        reason: reason,
        notes: notes,
        timestamp: timestamp,
        paperSize: primaryPrinter?.paperSize ?? PaperSize.mm80,
      );

      final res = await PrinterService.instance.sendRawBytes(slipBytes);
      return res.success;
    } catch (e) {
      debugPrint('printCashMovementSlip error: $e');
      return false;
    }
  }

  /// Prints the full End-of-Shift Z-Report on thermal printer.
  static Future<bool> printShiftZReport({
    required Map<String, dynamic> summary,
    bool includeDetailedRevenue = false,
    bool isTodaysReport = false,
  }) async {
    final res = await printShiftZReportResult(
      summary: summary,
      includeDetailedRevenue: includeDetailedRevenue,
      isTodaysReport: isTodaysReport,
    );
    return res.success;
  }

  /// Resolves header branding and paper size consistently for report previews
  /// and thermal print output.
  static Future<ReportHeaderInfo> resolveReportHeaderInfo() async {
    final bizConfig = BusinessModuleService.instance.currentConfig;
    final storedUser = await AuthService.instance.getStoredUser();
    final allPrinters = await PrinterService.instance.list();
    final reportPrinters = allPrinters
        .where((p) => p.isEnabled && !p.isUsbLabelPrinterMode && p.printReports)
        .toList();
    final orderPrinters =
        await PrinterService.instance.printersForRole(ReceiptRole.orderReceipt);
    final primaryPrinter = reportPrinters.isNotEmpty
        ? reportPrinters.first
        : (orderPrinters.isNotEmpty ? orderPrinters.first : null);

    final bizNameConfig = bizConfig.companyName.trim();
    final userBizName = storedUser?.companyName.trim();
    final primaryBizName = primaryPrinter?.businessName.trim();
    final bizName = bizNameConfig.isNotEmpty
        ? bizNameConfig
        : ((userBizName != null && userBizName.isNotEmpty)
            ? userBizName
            : ((primaryBizName != null && primaryBizName.isNotEmpty)
                ? primaryBizName
                : 'IQ Restaurant POS'));

    final bizAddress = bizConfig.address.trim();
    final userAddress = storedUser?.address?.trim();
    final address = bizAddress.isNotEmpty
        ? bizAddress
        : ((userAddress != null && userAddress.isNotEmpty)
            ? userAddress
            : null);

    final bizAddr1 = bizConfig.addrLine1.trim();
    final userAddr1 = storedUser?.addrLine1?.trim();
    final primaryAddr1 = primaryPrinter?.addrLine1?.trim();
    final addr1 = bizAddr1.isNotEmpty
        ? bizAddr1
        : ((userAddr1 != null && userAddr1.isNotEmpty)
            ? userAddr1
            : ((primaryAddr1 != null && primaryAddr1.isNotEmpty)
                ? primaryAddr1
                : null));

    final bizAddr2 = bizConfig.addrLine2.trim();
    final userAddr2 = storedUser?.addrLine2?.trim();
    final primaryAddr2 = primaryPrinter?.addrLine2?.trim();
    final addr2 = bizAddr2.isNotEmpty
        ? bizAddr2
        : ((userAddr2 != null && userAddr2.isNotEmpty)
            ? userAddr2
            : ((primaryAddr2 != null && primaryAddr2.isNotEmpty)
                ? primaryAddr2
                : null));

    final bizPhone = bizConfig.phone.trim();
    final userPhone = storedUser?.phone.trim();
    final primaryPhone = primaryPrinter?.phoneNumber?.trim();
    final phone = bizPhone.isNotEmpty
        ? bizPhone
        : ((userPhone != null && userPhone.isNotEmpty)
            ? userPhone
            : ((primaryPhone != null && primaryPhone.isNotEmpty)
                ? primaryPhone
                : null));

    Uint8List? logoBytes;
    final bizLogoPath = bizConfig.logoPath.trim();
    final bizLogoUrl = bizConfig.logoUrl.trim();
    final userLogoPath = storedUser?.logoPath?.trim();
    final primaryLogo = primaryPrinter?.storeLogoPath;

    final candidateLogoPath = bizLogoPath.isNotEmpty
        ? bizLogoPath
        : (bizLogoUrl.isNotEmpty
            ? bizLogoUrl
            : ((userLogoPath != null && userLogoPath.isNotEmpty)
                ? userLogoPath
                : primaryLogo));

    try {
      logoBytes = await PrinterService.instance.readLogoBytes(candidateLogoPath);
    } catch (_) {
      logoBytes = null;
    }

    return ReportHeaderInfo(
      businessName: bizName,
      address: address,
      addrLine1: addr1,
      addrLine2: addr2,
      phoneNumber: phone,
      paperSize: primaryPrinter?.paperSize ?? PaperSize.mm80,
      logoBytes: logoBytes,
    );
  }

  /// Prints formatted thermal report lines and returns the full [PrintResult].
  static Future<PrintResult> printThermalLines(
      List<ThermalReceiptLine> lines) async {
    if (!canPrintHere) {
      return PrintResult(success: false, error: PrintGate.reason);
    }
    try {
      final rawBytes = encodeThermalReceiptLines(lines);
      return await PrinterService.instance.sendRawBytes(rawBytes);
    } catch (e) {
      debugPrint('printThermalLines error: $e');
      return PrintResult(success: false, error: e.toString());
    }
  }

  /// Prints Shift / Today's / Terminal Z-Report and returns the detailed [PrintResult].
  static Future<PrintResult> printShiftZReportResult({
    required Map<String, dynamic> summary,
    bool includeDetailedRevenue = false,
    bool isTodaysReport = false,
  }) async {
    if (!canPrintHere) {
      return PrintResult(success: false, error: PrintGate.reason);
    }
    try {
      final header = await resolveReportHeaderInfo();
      Uint8List? prebuiltLogo;
      if (header.logoBytes != null && header.logoBytes!.isNotEmpty) {
        try {
          prebuiltLogo = await convertLogoToEscPos(header.logoBytes);
        } catch (_) {}
      }
      return await PrinterService.instance.sendReportPerPrinter(
        reportName: 'Cash Register Report',
        buildBytes: (printer) async => buildShiftZReport(
          businessName: header.businessName,
          address: header.address,
          addrLine1: header.addrLine1,
          addrLine2: header.addrLine2,
          phoneNumber: header.phoneNumber,
          summary: summary,
          paperSize: printer.paperSize,
          includeDetailedRevenue: includeDetailedRevenue,
          isTodaysReport: isTodaysReport,
          prebuiltLogoEscPos: prebuiltLogo,
        ),
      );
    } catch (e) {
      debugPrint('printShiftZReport error: $e');
      return PrintResult(success: false, error: e.toString());
    }
  }

  /// Prints Product Report (grouped by category) and returns the [PrintResult].
  static Future<PrintResult> printProductReportResult({
    required String targetDate,
    required List<Map<String, dynamic>> categories,
    required Map<String, dynamic> summary,
    String? printedAt,
    bool? showProductWithModifier,
  }) async {
    if (!canPrintHere) {
      return PrintResult(success: false, error: PrintGate.reason);
    }
    try {
      final header = await resolveReportHeaderInfo();
      final splitModifiers = showProductWithModifier ??
          (await SettingsService.instance.getOrderReceiptDisplaySettings())
              .showProductWithModifier;
      Uint8List? prebuiltLogo;
      if (header.logoBytes != null && header.logoBytes!.isNotEmpty) {
        try {
          prebuiltLogo = await convertLogoToEscPos(header.logoBytes);
        } catch (_) {}
      }
      return await PrinterService.instance.sendReportPerPrinter(
        reportName: 'Product Report',
        buildBytes: (printer) => buildProductReportAsync(
          businessName: header.businessName,
          address: header.address,
          addrLine1: header.addrLine1,
          addrLine2: header.addrLine2,
          phoneNumber: header.phoneNumber,
          targetDate: targetDate,
          categories: categories,
          summary: summary,
          paperSize: printer.paperSize,
          printedAt: printedAt,
          prebuiltLogoEscPos: prebuiltLogo,
          showProductWithModifier: splitModifiers,
        ),
      );
    } catch (e) {
      debugPrint('printProductReport error: $e');
      return PrintResult(success: false, error: e.toString());
    }
  }

  /// Prints Product Report on thermal printer.
  static Future<bool> printProductReport({
    required String targetDate,
    required List<Map<String, dynamic>> categories,
    required Map<String, dynamic> summary,
    String? printedAt,
    bool? showProductWithModifier,
  }) async {
    final res = await printProductReportResult(
      targetDate: targetDate,
      categories: categories,
      summary: summary,
      printedAt: printedAt,
      showProductWithModifier: showProductWithModifier,
    );
    return res.success;
  }

  /// Prints Category Report (continuous category product list with single overall summary)
  /// and returns the [PrintResult].
  static Future<PrintResult> printCategoryReportResult({
    required String targetDate,
    required List<Map<String, dynamic>> categories,
    required Map<String, dynamic> summary,
    String? printedAt,
  }) async {
    if (!canPrintHere) {
      return PrintResult(success: false, error: PrintGate.reason);
    }
    try {
      final header = await resolveReportHeaderInfo();
      Uint8List? prebuiltLogo;
      if (header.logoBytes != null && header.logoBytes!.isNotEmpty) {
        try {
          prebuiltLogo = await convertLogoToEscPos(header.logoBytes);
        } catch (_) {}
      }
      return await PrinterService.instance.sendReportPerPrinter(
        reportName: 'Category Report',
        buildBytes: (printer) => buildCategoryReportAsync(
          businessName: header.businessName,
          address: header.address,
          addrLine1: header.addrLine1,
          addrLine2: header.addrLine2,
          phoneNumber: header.phoneNumber,
          targetDate: targetDate,
          categories: categories,
          summary: summary,
          paperSize: printer.paperSize,
          printedAt: printedAt,
          prebuiltLogoEscPos: prebuiltLogo,
        ),
      );
    } catch (e) {
      debugPrint('printCategoryReport error: $e');
      return PrintResult(success: false, error: e.toString());
    }
  }

  /// Prints Category Report on thermal printer.
  static Future<bool> printCategoryReport({
    required String targetDate,
    required List<Map<String, dynamic>> categories,
    required Map<String, dynamic> summary,
    String? printedAt,
  }) async {
    final res = await printCategoryReportResult(
      targetDate: targetDate,
      categories: categories,
      summary: summary,
      printedAt: printedAt,
    );
    return res.success;
  }

  /// Prints Hourly Sales Report and returns the [PrintResult].
  static Future<PrintResult> printHourlyReportResult({
    required String targetDate,
    required List<Map<String, dynamic>> hours,
    required Map<String, dynamic> summary,
    String? printedAt,
  }) async {
    if (!canPrintHere) {
      return PrintResult(success: false, error: PrintGate.reason);
    }
    try {
      final header = await resolveReportHeaderInfo();
      Uint8List? prebuiltLogo;
      if (header.logoBytes != null && header.logoBytes!.isNotEmpty) {
        try {
          prebuiltLogo = await convertLogoToEscPos(header.logoBytes);
        } catch (_) {}
      }
      return await PrinterService.instance.sendReportPerPrinter(
        reportName: 'Hourly Report',
        buildBytes: (printer) async => buildHourlyReport(
          businessName: header.businessName,
          address: header.address,
          addrLine1: header.addrLine1,
          addrLine2: header.addrLine2,
          phoneNumber: header.phoneNumber,
          targetDate: targetDate,
          hours: hours,
          summary: summary,
          paperSize: printer.paperSize,
          printedAt: printedAt,
          prebuiltLogoEscPos: prebuiltLogo,
        ),
      );
    } catch (e) {
      debugPrint('printHourlyReport error: $e');
      return PrintResult(success: false, error: e.toString());
    }
  }

  /// Prints Hourly Sales Report on thermal printer.
  static Future<bool> printHourlyReport({
    required String targetDate,
    required List<Map<String, dynamic>> hours,
    required Map<String, dynamic> summary,
    String? printedAt,
  }) async {
    final res = await printHourlyReportResult(
      targetDate: targetDate,
      hours: hours,
      summary: summary,
      printedAt: printedAt,
    );
    return res.success;
  }

  /// Prints the full Daily Consolidated Cash Report on thermal printer.
  static Future<bool> printDailyConsolidatedReport({
    required String targetDate,
    required Map<String, dynamic> summary,
    required List<dynamic> shifts,
  }) async {
    if (!canPrintHere) return false;
    try {
      final header = await resolveReportHeaderInfo();
      Uint8List? prebuiltLogo;
      if (header.logoBytes != null && header.logoBytes!.isNotEmpty) {
        try {
          prebuiltLogo = await convertLogoToEscPos(header.logoBytes);
        } catch (_) {}
      }

      final res = await PrinterService.instance.sendReportPerPrinter(
        reportName: 'Daily Consolidated Report',
        buildBytes: (printer) async => buildDailyConsolidatedReport(
          businessName: header.businessName,
          address: header.address,
          addrLine1: header.addrLine1,
          addrLine2: header.addrLine2,
          phoneNumber: header.phoneNumber,
          targetDate: targetDate,
          summary: summary,
          shifts: shifts,
          paperSize: printer.paperSize,
          prebuiltLogoEscPos: prebuiltLogo,
        ),
      );
      return res.success;
    } catch (e) {
      debugPrint('printDailyConsolidatedReport error: $e');
      return false;
    }
  }
}
