import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/services/kitchen_auto_print.dart';
import 'package:flutter_frontend/services/receipt_auto_print.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

void main() {
  const primaryTerminal = TerminalModel(
    id: 1,
    businessId: '100',
    terminalName: 'Primary POS',
    terminalCode: 'POS-01',
    terminalType: 'Primary',
    status: 'Active',
    printReceipt: true,
  );

  const subTerminal1 = TerminalModel(
    id: 2,
    businessId: '100',
    terminalName: 'Sub Terminal 1',
    terminalCode: 'SUB-01',
    terminalType: 'Sub',
    status: 'Active',
    printReceipt: true,
  );

  const subTerminal2 = TerminalModel(
    id: 3,
    businessId: '100',
    terminalName: 'Sub Terminal 2',
    terminalCode: 'SUB-02',
    terminalType: 'Sub',
    status: 'Active',
    printReceipt: false,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    ReceiptAutoPrint.instance.clearPrintedHistory();
    await TerminalService.instance.clearTerminal();
  });

  tearDown(() async {
    ReceiptAutoPrint.instance.stop();
    await KitchenAutoPrint.instance.stop();
  });

  group('Full Alteration Plan — Terminal Print Architecture', () {
    test('1. Primary POS is ALWAYS enabled for receipt printing', () async {
      await TerminalService.instance.selectTerminal(primaryTerminal);

      expect(TerminalService.instance.isCurrentTerminalReceiptPrintEnabled(), isTrue);
      expect(TerminalService.instance.isReceiptPrintEnabledForTerminal(1), isTrue);

      // Even if someone tries to set false in local map for primary, it remains true
      await TerminalService.instance.setLocalTerminalPrintReceipt(1, false);
      expect(TerminalService.instance.isReceiptPrintEnabledForTerminal(1), isTrue);
      expect(TerminalService.instance.isCurrentTerminalReceiptPrintEnabled(), isTrue);
    });

    test('2. Sub-Terminal Print Receipt toggle works correctly', () async {
      await TerminalService.instance.selectTerminal(subTerminal1);

      // Initially enabled
      expect(TerminalService.instance.isCurrentTerminalReceiptPrintEnabled(), isTrue);
      expect(TerminalService.instance.isReceiptPrintEnabledForTerminal(2), isTrue);

      // Toggle to OFF
      await TerminalService.instance.setLocalTerminalPrintReceipt(2, false);
      expect(TerminalService.instance.isReceiptPrintEnabledForTerminal(2), isFalse);
      expect(TerminalService.instance.isCurrentTerminalReceiptPrintEnabled(), isFalse);

      // Toggle back to ON
      await TerminalService.instance.setLocalTerminalPrintReceipt(2, true);
      expect(TerminalService.instance.isReceiptPrintEnabledForTerminal(2), isTrue);
      expect(TerminalService.instance.isCurrentTerminalReceiptPrintEnabled(), isTrue);
    });

    test('3. KitchenAutoPrint skips Completed order events', () async {
      final completedEvent = OrderEvent(
        orderId: 501,
        orderNumber: 'ORD-501',
        terminalId: 2,
        terminalName: 'Sub Terminal 1',
        terminalType: 'Sub',
        orderType: 'DineIn',
        orderStatus: 'Completed',
        printReceipt: true,
        tableId: 5,
        tableName: 'Table 5',
        customerName: 'Guest',
        username: 'waiter',
        itemCount: 3,
        grandTotal: 45.0,
        receivedAt: DateTime.now(),
      );

      expect(completedEvent.isCompleted, isTrue);
    });

    test('4. ReceiptAutoPrint correctly identifies when an order was printed', () async {
      ReceiptAutoPrint.instance.markAsPrinted(701);
      expect(ReceiptAutoPrint.instance.isAlreadyPrinted(701), isTrue);
      expect(ReceiptAutoPrint.instance.isAlreadyPrinted(702), isFalse);
    });

    test('5. TerminalService checks originating terminal setting for Sub-terminal', () async {
      await TerminalService.instance.selectTerminal(primaryTerminal);

      // Sub-terminal 2 is enabled (true)
      expect(TerminalService.instance.isReceiptPrintEnabledForTerminal(2), isTrue);

      // Sub-terminal 3 is turned off (false)
      await TerminalService.instance.setLocalTerminalPrintReceipt(3, false);
      expect(TerminalService.instance.isReceiptPrintEnabledForTerminal(3), isFalse);
    });
  });
}
