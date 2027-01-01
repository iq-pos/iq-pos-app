import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/printing/esc_pos.dart';
import 'package:flutter_frontend/widgets/thermal_receipt_preview.dart';

const List<int> _escInit = [0x1b, 0x40];
const List<int> _setLeftMarginZero = [0x1d, 0x4c, 0x00, 0x00];
const List<int> _fontB = [0x1b, 0x4d, 0x01];
const List<int> _sizeDouble = [0x1d, 0x21, 0x11];
const List<int> _sizeDoubleHeight = [0x1d, 0x21, 0x01];

bool _containsBytes(Uint8List haystack, List<int> needle) {
  if (needle.isEmpty || haystack.length < needle.length) return false;
  for (var i = 0; i <= haystack.length - needle.length; i++) {
    var matched = true;
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) {
        matched = false;
        break;
      }
    }
    if (matched) return true;
  }
  return false;
}

bool _startsWithBytes(Uint8List haystack, List<int> prefix) {
  if (haystack.length < prefix.length) return false;
  for (var i = 0; i < prefix.length; i++) {
    if (haystack[i] != prefix[i]) return false;
  }
  return true;
}

ReceiptData _sampleReceipt(String paperSize, {PrintDocument doc = PrintDocument.receipt}) {
  return ReceiptData(
    businessName: 'IQ Test Cafe',
    addrLine1: '123 Main St',
    paperSize: paperSize,
    document: doc,
    order: ReceiptOrder(
      orderNumber: 'ORD-1001',
      status: 'Completed',
      orderType: 'DineIn',
      tableName: 'T1',
      pax: 2,
      subtotal: 100,
      total: 105,
      payableAmount: 105,
      paymentMethod: 'Cash',
      createdAt: DateTime(2026, 12, 30, 12, 0),
    ),
    items: const [
      ReceiptItem(
        cartItemId: 1,
        productId: 10,
        name: 'Margherita Pizza',
        quantity: 2,
        lineTotal: 100,
      ),
    ],
  );
}

void main() {
  test('58mm keeps 32 chars/line, uses full-width Font A + double-height only across all modules; 80mm stays untouched',
      () async {
    expect(charsPerLine[PaperSize.mm58], 32);
    expect(charsPerLine[PaperSize.mm80], 48);

    final prefix58 = [..._escInit, ..._setLeftMarginZero];
    final prefix80 = [..._escInit, ..._setLeftMarginZero];

    final cases = <String, ({Uint8List b58, Uint8List b80, bool hasHeading})>{
      'Order Receipt': (
        b58: await buildReceiptBuffer(_sampleReceipt(PaperSize.mm58)),
        b80: await buildReceiptBuffer(_sampleReceipt(PaperSize.mm80)),
        hasHeading: false,
      ),
      'Kitchen Ticket': (
        b58: await buildReceiptBuffer(
          _sampleReceipt(PaperSize.mm58, doc: PrintDocument.kitchenTicket),
        ),
        b80: await buildReceiptBuffer(
          _sampleReceipt(PaperSize.mm80, doc: PrintDocument.kitchenTicket),
        ),
        hasHeading: true,
      ),
      'Void Ticket': (
        b58: await buildReceiptBuffer(
          _sampleReceipt(PaperSize.mm58, doc: PrintDocument.voidTicket),
        ),
        b80: await buildReceiptBuffer(
          _sampleReceipt(PaperSize.mm80, doc: PrintDocument.voidTicket),
        ),
        hasHeading: true,
      ),
      'Cash Slip': (
        b58: buildCashMovementSlip(
          businessName: 'IQ Test Cafe',
          slipType: 'CASH IN',
          shiftNumber: 'SH-1',
          terminalName: 'POS-1',
          cashierName: 'Alice',
          amount: 500,
          reason: 'Opening Float',
          paperSize: PaperSize.mm58,
          timestamp: DateTime(2026, 12, 30, 9, 0),
        ),
        b80: buildCashMovementSlip(
          businessName: 'IQ Test Cafe',
          slipType: 'CASH IN',
          shiftNumber: 'SH-1',
          terminalName: 'POS-1',
          cashierName: 'Alice',
          amount: 500,
          reason: 'Opening Float',
          paperSize: PaperSize.mm80,
          timestamp: DateTime(2026, 12, 30, 9, 0),
        ),
        hasHeading: true,
      ),
      'QR Placard': (
        b58: await buildQrPlacardBuffer(
          businessName: 'IQ Test Cafe',
          title: 'Table T1',
          subtitle: 'Scan to order',
          qrUrl: 'https://example.com/qr',
          paperSize: PaperSize.mm58,
        ),
        b80: await buildQrPlacardBuffer(
          businessName: 'IQ Test Cafe',
          title: 'Table T1',
          subtitle: 'Scan to order',
          qrUrl: 'https://example.com/qr',
          paperSize: PaperSize.mm80,
        ),
        hasHeading: true,
      ),
      'Shift Z-Report': (
        b58: buildShiftZReport(
          businessName: 'IQ Test Cafe',
          summary: const {'shift_number': 'SH-1', 'gross_sales': 100},
          paperSize: PaperSize.mm58,
        ),
        b80: buildShiftZReport(
          businessName: 'IQ Test Cafe',
          summary: const {'shift_number': 'SH-1', 'gross_sales': 100},
          paperSize: PaperSize.mm80,
        ),
        hasHeading: true,
      ),
      'Product Report': (
        b58: buildProductReport(
          businessName: 'IQ Test Cafe',
          targetDate: '2026-12-30',
          categories: const [],
          summary: const {},
          paperSize: PaperSize.mm58,
        ),
        b80: buildProductReport(
          businessName: 'IQ Test Cafe',
          targetDate: '2026-12-30',
          categories: const [],
          summary: const {},
          paperSize: PaperSize.mm80,
        ),
        hasHeading: true,
      ),
      'Category Report': (
        b58: buildCategoryReport(
          businessName: 'IQ Test Cafe',
          targetDate: '2026-12-30',
          categories: const [],
          summary: const {},
          paperSize: PaperSize.mm58,
        ),
        b80: buildCategoryReport(
          businessName: 'IQ Test Cafe',
          targetDate: '2026-12-30',
          categories: const [],
          summary: const {},
          paperSize: PaperSize.mm80,
        ),
        hasHeading: true,
      ),
      'Hourly Report': (
        b58: buildHourlyReport(
          businessName: 'IQ Test Cafe',
          targetDate: '2026-12-30',
          hours: const [],
          summary: const {},
          paperSize: PaperSize.mm58,
        ),
        b80: buildHourlyReport(
          businessName: 'IQ Test Cafe',
          targetDate: '2026-12-30',
          hours: const [],
          summary: const {},
          paperSize: PaperSize.mm80,
        ),
        hasHeading: true,
      ),
      'Daily Consolidated Report': (
        b58: buildDailyConsolidatedReport(
          businessName: 'IQ Test Cafe',
          targetDate: '2026-12-30',
          shifts: const [],
          summary: const {},
          paperSize: PaperSize.mm58,
        ),
        b80: buildDailyConsolidatedReport(
          businessName: 'IQ Test Cafe',
          targetDate: '2026-12-30',
          shifts: const [],
          summary: const {},
          paperSize: PaperSize.mm80,
        ),
        hasHeading: true,
      ),
    };

    for (final entry in cases.entries) {
      final name = entry.key;
      final b58 = entry.value.b58;
      final b80 = entry.value.b80;
      expect(_startsWithBytes(b58, prefix58), isTrue, reason: '$name 58mm prefix must match full-width Font A');
      expect(_containsBytes(b58, _fontB), isFalse, reason: '$name 58mm must not emit ESC M 1 (leaves blank right margin at 32cpl)');
      expect(_containsBytes(b58, _sizeDouble), isFalse, reason: '$name 58mm must not emit GS ! 0x11');
      if (entry.value.hasHeading) {
        expect(_containsBytes(b58, _sizeDoubleHeight), isTrue, reason: '$name 58mm must emit GS ! 0x01');
        expect(_containsBytes(b80, _sizeDouble), isTrue, reason: '$name 80mm must keep GS ! 0x11');
      }
      expect(_startsWithBytes(b80, prefix80), isTrue, reason: '$name 80mm prefix must match existing');
      expect(_containsBytes(b80, _fontB), isFalse, reason: '$name 80mm must not emit ESC M 1');
      expect(_containsBytes(b80, _sizeDoubleHeight), isFalse, reason: '$name 80mm must not emit GS ! 0x01');
    }
  });

  testWidgets('ThermalReceiptPreview uses smaller font for 58mm while keeping 80mm untouched',
      (tester) async {
    final sampleLines = const [
      ThermalReceiptLine('TITLE', align: ThermalLineAlign.center, doubleSize: true, bold: true),
      ThermalReceiptLine('Item line'),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ThermalReceiptPreview(lines: sampleLines, paperSize: PaperSize.mm58),
        ),
      ),
    );
    await tester.pump();
    final title58 = tester.widget<Text>(find.text('TITLE'));
    final item58 = tester.widget<Text>(find.text('Item line'));
    expect(title58.style?.fontSize, 12.5);
    expect(item58.style?.fontSize, 9.5);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ThermalReceiptPreview(lines: sampleLines, paperSize: PaperSize.mm80),
        ),
      ),
    );
    await tester.pump();
    final title80 = tester.widget<Text>(find.text('TITLE'));
    final item80 = tester.widget<Text>(find.text('Item line'));
    expect(title80.style?.fontSize, 16.0);
    expect(item80.style?.fontSize, 11.5);
  });

  test('58mm reports use full-width Font A alignment and fit key labels within 32 chars', () {
    const alignLeft = [0x1b, 0x61, 0x00];
    const alignCenter = [0x1b, 0x61, 0x01];

    final zLines = buildShiftZReportLines(
      businessName: 'New Account',
      summary: const {
        'shift_number': 'TODAY (2027-01-01)',
        'status': 'Closed',
        'opening_float': 1000,
        'cash_in': 200,
        'cash_out': 50,
        'cash_sales': 757.10,
        'cash_order_count': 5,
        'cash_refunds': 0,
        'cash_refund_count': 0,
        'actual_cash': 1907.10,
        'discrepancy': 0,
        'z_report_revenue': {
          'gross_sales': 757.10,
          'discount': 0,
          'coupons': 0,
          'gst': 0,
          'round_off': 0,
          'coupon_breakdown': {
            'total_coupon_discount': 0,
            'total_coupon_promo_code': 0,
            'total_coupon_voucher': 0,
          },
        },
      },
      paperSize: PaperSize.mm58,
      includeDetailedRevenue: true,
    );

    for (final line in zLines) {
      expect(
        line.text.length,
        lessThanOrEqualTo(32),
        reason: '58mm Z-Report line exceeded 32 chars: "${line.text}" (${line.text.length})',
      );
    }

    final z58Bytes = encodeThermalReceiptLines(zLines, paperSize: PaperSize.mm58);
    expect(_containsBytes(z58Bytes, alignCenter), isTrue);
    expect(_containsBytes(z58Bytes, alignLeft), isTrue);
    expect(_containsBytes(z58Bytes, _fontB), isFalse);

    final daily58Bytes = buildDailyConsolidatedReport(
      businessName: 'New Account',
      targetDate: '2027-01-01',
      shifts: const [],
      summary: const {
        'total_opening_float': 1000,
        'total_cash_sales': 757.10,
        'total_cash_refunds': 0,
      },
      paperSize: PaperSize.mm58,
    );
    expect(_containsBytes(daily58Bytes, _fontB), isFalse);
    expect(_containsBytes(daily58Bytes, alignCenter), isTrue);
    expect(_containsBytes(daily58Bytes, alignLeft), isTrue);
  });
}
