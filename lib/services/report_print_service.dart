import 'package:flutter/foundation.dart';

import '../models/printer_settings_model.dart';
import '../printing/esc_pos.dart';
import '../printing/lan_printer.dart';
import '../printing/usb_printer.dart';
import 'print_gate.dart';
import 'printer_service.dart';
import 'receipt_service.dart';
import 'terminal_service.dart';

// ══════════════════════════════════════════════════════
//  REPORT PRINT SERVICE
//
//  Formats the current dashboard report data into an ESC/POS receipt
//  and sends it to the thermal printer. This prints the data ALREADY
//  displayed on screen — no database reload.
// ══════════════════════════════════════════════════════

class ReportPrintService {
  ReportPrintService._();

  /// Optional test seam to intercept dispatched print buffers for LAN & USB printers.
  @visibleForTesting
  static Future<void> Function(PrinterSettings printer, Uint8List buffer)?
      printDispatcherOverride;

  /// Format and print the analytics report on all connected and configured LAN and USB thermal printers.
  ///
  /// [stats] is the API response `stats` map.
  /// [paymentBreakdown] is the API response `payment_breakdown` map.
  /// [orderTypeBreakdown] is the API response `order_type_breakdown` map.
  /// [productAnalysis] is the API response `product_analysis` list.
  /// [categoryAnalysis] is the API response `category_analysis` list.
  /// [startDate] / [endDate] are the filter dates.
  static Future<PrintResult> printReport({
    required Map<String, dynamic> stats,
    Map<String, dynamic>? paymentBreakdown,
    Map<String, dynamic>? orderTypeBreakdown,
    List<dynamic>? productAnalysis,
    List<dynamic>? categoryAnalysis,
    required String startDate,
    required String endDate,
  }) async {
    if (!PrintGate.allowed) {
      return const PrintResult(
          success: false, error: 'Printing not allowed on this terminal.');
    }

    if (!TerminalService.instance.isCurrentTerminalReceiptPrintEnabled()) {
      return const PrintResult(
          success: false,
          error: 'Receipt printing disabled for this terminal.');
    }

    // Include all currently configured and enabled LAN and USB printers where printReports is true
    final allPrinters = await PrinterService.instance.list();
    final eligiblePrinters = allPrinters.where((p) {
      if (!p.isEnabled) return false;
      if (!p.printReports) return false;
      if (p.connectionType == 'lan') {
        return p.ipAddress != null && p.ipAddress!.trim().isNotEmpty;
      }
      return true; // USB printer
    }).toList();

    if (eligiblePrinters.isEmpty) {
      return const PrintResult(
        success: false,
        error:
            'No active printer has report printing enabled. Please enable "Print Reports" in Printer Settings.',
      );
    }

    final header = await ReceiptService.resolveReportHeaderInfo();
    Uint8List? logoEscPos;
    if (header.logoBytes != null && header.logoBytes!.isNotEmpty) {
      try {
        logoEscPos = await convertLogoToEscPos(header.logoBytes);
      } catch (_) {}
    }

    final printed = <String>[];
    final failures = <String>[];

    // Trigger print operation for every eligible printer (both LAN and USB)
    for (final printer in eligiblePrinters) {
      final buffer = _buildReportBuffer(
        stats: stats,
        paymentBreakdown: paymentBreakdown ?? {},
        orderTypeBreakdown: orderTypeBreakdown ?? {},
        productAnalysis: (productAnalysis ?? []).cast<Map<String, dynamic>>(),
        categoryAnalysis: (categoryAnalysis ?? []).cast<Map<String, dynamic>>(),
        startDate: startDate,
        endDate: endDate,
        paperSize: printer.paperSize,
        logoEscPos: logoEscPos,
        businessName: header.businessName,
        address: header.address,
        addrLine1: header.addrLine1,
        addrLine2: header.addrLine2,
        phoneNumber: header.phoneNumber,
      );

      try {
        if (printDispatcherOverride != null) {
          await printDispatcherOverride!(printer, buffer);
        } else if (printer.connectionType == 'lan') {
          await sendToLanPrinter(printer.ipAddress, printer.port, buffer);
        } else {
          await sendRawToUsb(
            deviceName: printer.usbDeviceKey ?? printer.printerName,
            bytes: buffer,
          );
        }
        printed.add(printer.printerName);
      } catch (e) {
        failures.add('${printer.printerName}: $e');
      }
    }

    if (printed.isEmpty) {
      return PrintResult(
        success: false,
        error: failures.isNotEmpty
            ? 'Printing failed on ${failures.join('; ')}'
            : 'Print failed on all printers.',
      );
    }

    return PrintResult(
      success: true,
      printerName: printed.join(', '),
      error: failures.isEmpty ? null : 'Failed on: ${failures.join('; ')}',
    );
  }

  static Uint8List _buildReportBuffer({
    required Map<String, dynamic> stats,
    required Map<String, dynamic> paymentBreakdown,
    required Map<String, dynamic> orderTypeBreakdown,
    required List<Map<String, dynamic>> productAnalysis,
    required List<Map<String, dynamic>> categoryAnalysis,
    required String startDate,
    required String endDate,
    required String paperSize,
    Uint8List? logoEscPos,
    String? businessName,
    String? address,
    String? addrLine1,
    String? addrLine2,
    String? phoneNumber,
  }) {
    final width = charsPerLine[paperSize] ?? 48;
    final chunks = <Uint8List>[];

    // ESC/POS init
    chunks.add(Uint8List.fromList([0x1b, 0x40])); // init
    chunks.add(Uint8List.fromList([0x1d, 0x4c, 0x00, 0x00])); // left margin 0

    // ── Header ──
    chunks.add(Uint8List.fromList([0x1b, 0x61, 0x01])); // center
    if (logoEscPos != null && logoEscPos.isNotEmpty) {
      chunks.add(logoEscPos);
    }
    if (businessName != null && businessName.trim().isNotEmpty) {
      chunks.add(Uint8List.fromList([0x1b, 0x45, 0x01])); // bold on
      chunks.add(_bytes('${businessName.trim()}\n'));
      chunks.add(Uint8List.fromList([0x1b, 0x45, 0x00])); // bold off
    }
    if (address != null && address.trim().isNotEmpty) {
      chunks.add(_bytes('${address.trim()}\n'));
    }
    if (addrLine1 != null && addrLine1.trim().isNotEmpty && addrLine1.trim() != address?.trim()) {
      chunks.add(_bytes('${addrLine1.trim()}\n'));
    }
    if (addrLine2 != null && addrLine2.trim().isNotEmpty) {
      chunks.add(_bytes('${addrLine2.trim()}\n'));
    }
    if (phoneNumber != null && phoneNumber.trim().isNotEmpty) {
      chunks.add(_bytes('Tel: ${phoneNumber.trim()}\n'));
    }
    chunks.add(_bytes('${'=' * width}\n'));
    chunks.add(Uint8List.fromList([0x1b, 0x45, 0x01])); // bold on
    chunks.add(_bytes('ANALYTICS REPORT\n'));
    chunks.add(Uint8List.fromList([0x1b, 0x45, 0x00])); // bold off
    chunks.add(_bytes('$startDate to $endDate\n'));
    chunks.add(
        _bytes('${DateTime.now().toString().substring(0, 19)}\n'));
    chunks.add(Uint8List.fromList([0x1b, 0x61, 0x00])); // left align
    chunks.add(_bytes('${'=' * width}\n'));

    // ── 1. Sales Summary ──
    chunks.add(Uint8List.fromList([0x1b, 0x45, 0x01]));
    chunks.add(_bytes('SALES SUMMARY\n'));
    chunks.add(Uint8List.fromList([0x1b, 0x45, 0x00]));
    chunks.add(_bytes('${'-' * width}\n'));

    final grossSales = _toDouble(stats['total_sales']);
    final totalDiscount = _toDouble(stats['total_discount']);
    final totalTax = _toDouble(stats['total_tax']);
    final netSales = _toDouble(stats['net_sales']);
    final totalRevenue = _toDouble(stats['total_revenue']);

    chunks.add(_bytes('${padLine('Gross Sales', _money(grossSales), width)}\n'));
    chunks.add(_bytes(
        '${padLine('Total Discounts', '- ${_money(totalDiscount)}', width)}\n'));
    chunks.add(
        _bytes('${padLine('Total Tax', '+ ${_money(totalTax)}', width)}\n'));
    chunks.add(_bytes('${padLine('Net Sales', _money(netSales), width)}\n'));
    chunks.add(
        _bytes('${padLine('Total Revenue', _money(totalRevenue), width)}\n'));
    chunks.add(_bytes('${'=' * width}\n'));

    // ── 2. Order Statistics ──
    chunks.add(Uint8List.fromList([0x1b, 0x45, 0x01]));
    chunks.add(_bytes('ORDER STATISTICS\n'));
    chunks.add(Uint8List.fromList([0x1b, 0x45, 0x00]));
    chunks.add(_bytes('${'-' * width}\n'));

    final totalOrders = _toInt(stats['total_orders']);
    final completed = _toInt(stats['completed_orders']);
    final pending = _toInt(stats['pending_orders']);
    final cancelled = _toInt(stats['cancelled_orders']);
    final aov = _toDouble(stats['average_order_value']);

    chunks.add(
        _bytes('${padLine('Total Orders', '$totalOrders', width)}\n'));
    chunks.add(_bytes('${padLine('Completed', '$completed', width)}\n'));
    chunks.add(_bytes('${padLine('Pending', '$pending', width)}\n'));
    chunks.add(_bytes('${padLine('Cancelled', '$cancelled', width)}\n'));
    chunks.add(
        _bytes('${padLine('Avg Order Value', _money(aov), width)}\n'));
    chunks.add(_bytes('${'=' * width}\n'));

    // ── 3. Payment Method Breakdown ──
    if (paymentBreakdown.isNotEmpty) {
      chunks.add(Uint8List.fromList([0x1b, 0x45, 0x01]));
      chunks.add(_bytes('PAYMENT METHODS\n'));
      chunks.add(Uint8List.fromList([0x1b, 0x45, 0x00]));
      chunks.add(_bytes('${'-' * width}\n'));

      paymentBreakdown.forEach((method, data) {
        if (data is Map) {
          final amount = _toDouble(data['total_amount']);
          final count = _toInt(data['transaction_count']);
          chunks.add(_bytes(
              '${padLine('$method ($count)', _money(amount), width)}\n'));
        }
      });
      chunks.add(_bytes('${'=' * width}\n'));
    }

    // ── 4. Order Type Breakdown ──
    if (orderTypeBreakdown.isNotEmpty) {
      chunks.add(Uint8List.fromList([0x1b, 0x45, 0x01]));
      chunks.add(_bytes('ORDER TYPES\n'));
      chunks.add(Uint8List.fromList([0x1b, 0x45, 0x00]));
      chunks.add(_bytes('${'-' * width}\n'));

      orderTypeBreakdown.forEach((type, data) {
        if (data is Map) {
          final label = type == 'DineIn'
              ? 'Dine-In'
              : type == 'QuickSale'
                  ? 'Quick Sale'
                  : type;
          final revenue = _toDouble(data['revenue']);
          final count = _toInt(data['order_count']);
          chunks.add(_bytes(
              '${padLine('$label ($count)', _money(revenue), width)}\n'));
        }
      });
      chunks.add(_bytes('${'=' * width}\n'));
    }

    // ── 5. Top Products ──
    if (productAnalysis.isNotEmpty) {
      chunks.add(Uint8List.fromList([0x1b, 0x45, 0x01]));
      chunks.add(_bytes('TOP PRODUCTS\n'));
      chunks.add(Uint8List.fromList([0x1b, 0x45, 0x00]));
      chunks.add(_bytes('${'-' * width}\n'));

      for (int i = 0; i < productAnalysis.length && i < 5; i++) {
        final p = productAnalysis[i];
        final name = '${i + 1}. ${p['product_name'] ?? 'Unknown'}';
        final sales = _money(_toDouble(p['total_sales']));
        final truncName = name.length > width - 12
            ? name.substring(0, width - 12)
            : name;
        chunks
            .add(_bytes('${padLine(truncName, sales, width)}\n'));
      }
      chunks.add(_bytes('${'=' * width}\n'));
    }

    // ── 6. Top Categories ──
    if (categoryAnalysis.isNotEmpty) {
      chunks.add(Uint8List.fromList([0x1b, 0x45, 0x01]));
      chunks.add(_bytes('TOP CATEGORIES\n'));
      chunks.add(Uint8List.fromList([0x1b, 0x45, 0x00]));
      chunks.add(_bytes('${'-' * width}\n'));

      for (int i = 0; i < categoryAnalysis.length && i < 5; i++) {
        final c = categoryAnalysis[i];
        final name = '${i + 1}. ${c['category_name'] ?? 'Unknown'}';
        final sales = _money(_toDouble(c['total_sales']));
        final truncName = name.length > width - 12
            ? name.substring(0, width - 12)
            : name;
        chunks
            .add(_bytes('${padLine(truncName, sales, width)}\n'));
      }
    }

    // ── Feed + Cut ──
    chunks.add(_bytes('\n\n\n'));
    chunks.add(Uint8List.fromList([0x1d, 0x56, 0x41, 0x03])); // partial cut

    // Merge all chunks
    int totalLen = 0;
    for (final c in chunks) {
      totalLen += c.length;
    }
    final result = Uint8List(totalLen);
    int offset = 0;
    for (final c in chunks) {
      result.setRange(offset, offset + c.length, c);
      offset += c.length;
    }
    return result;
  }

  static Uint8List _bytes(String s) => Uint8List.fromList(s.codeUnits);

  static String _money(double amount) {
    return 'Rs ${amount.toStringAsFixed(2)}';
  }

  static double _toDouble(dynamic v) {
    if (v is double) return v;
    if (v is int) return v.toDouble();
    if (v is String) return double.tryParse(v) ?? 0.0;
    return 0.0;
  }

  static int _toInt(dynamic v) {
    if (v is int) return v;
    if (v is double) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }
}
