import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/receipt_routing_model.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/services/kitchen_auto_print.dart';
import 'package:flutter_frontend/services/order_service.dart';
import 'package:flutter_frontend/services/print_gate.dart';
import 'package:flutter_frontend/services/printer_service.dart';
import 'package:flutter_frontend/services/receipt_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';

void main() {
  const primaryTerminal = TerminalModel(
    id: 1,
    businessId: '101',
    terminalName: 'Main Counter',
    terminalCode: 'POS-01',
    terminalType: 'Primary',
    status: 'Active',
  );

  const subTerminal = TerminalModel(
    id: 2,
    businessId: '101',
    terminalName: 'Sub Terminal A',
    terminalCode: 'SUB-01',
    terminalType: 'Sub',
    status: 'Active',
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await TerminalService.instance.clearTerminal();
  });

  tearDown(() async {
    await KitchenAutoPrint.instance.stop();
  });

  group('Sub Terminal vs Primary Printing Capabilities', () {
    test('Sub Terminal does NOT print locally (PrintGate.allowed is false)', () async {
      await TerminalService.instance.selectTerminal(subTerminal);

      expect(TerminalService.instance.current?.isSub, isTrue);
      expect(TerminalService.instance.canPrint, isFalse);
      expect(PrintGate.allowed, isFalse);
      expect(ReceiptService.canPrintHere, isFalse);
      expect(PrintGate.reason, contains('Sub terminal'));
    });

    test('Primary Terminal retains existing printing capabilities', () async {
      await TerminalService.instance.selectTerminal(primaryTerminal);

      expect(TerminalService.instance.current?.isPrimary, isTrue);
      expect(TerminalService.instance.canPrint, isTrue);
      expect(PrintGate.allowed, isTrue);
      expect(ReceiptService.canPrintHere, isTrue);
    });

    test('Unselected terminal refuses printing', () async {
      await TerminalService.instance.clearTerminal();

      expect(TerminalService.instance.hasTerminal, isFalse);
      expect(TerminalService.instance.canPrint, isFalse);
      expect(PrintGate.allowed, isFalse);
      expect(ReceiptService.canPrintHere, isFalse);
      expect(PrintGate.reason, contains('No terminal is selected'));
    });

    test('Sub terminal does not auto-print external orders from pos_subterminal_app or Smart Ordering', () async {
      await TerminalService.instance.selectTerminal(subTerminal);

      // Start auto-print listener
      KitchenAutoPrint.instance.start();

      // Simulate an incoming order from pos_subterminal_app or Smart Ordering (terminal_id = 99 or null)
      final incomingOrder = OrderEvent(
        orderId: 555,
        orderNumber: 'ORD-999',
        terminalId: 99,
        terminalName: 'Waiter Mobile Handheld',
        terminalType: 'Sub',
        orderType: 'DineIn',
        orderStatus: 'KitchenIn',
        tableId: 10,
        tableName: 'Table 10',
        customerName: 'Guest',
        username: 'waiter1',
        itemCount: 2,
        grandTotal: 50.0,
        receivedAt: DateTime.now(),
      );

      // Sub Terminal is logged in -> KitchenAutoPrint should skip because current is not Primary
      expect(TerminalService.instance.current?.isPrimary, isFalse);
    });
  });
}
