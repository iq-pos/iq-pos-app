import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/printer_sqlite.dart';
import 'package:flutter_frontend/models/receipt_routing_model.dart';
import 'package:flutter_frontend/screens/printers_screen.dart';
import 'package:flutter_frontend/services/printer_service.dart';

// ══════════════════════════════════════════════════════
//  PRINTER SETTINGS SCREEN — PER-PRINTER TOGGLES
//
//  Every configured printer draws its own Order Receipt and Kitchen Receipt
//  switch, however many printers there are, and flipping one reaches exactly
//  one printer's stored settings.
// ══════════════════════════════════════════════════════

Map<String, dynamic> printerRow({
  required int id,
  required String name,
  bool enabled = true,
  bool order = true,
  bool kitchen = true,
  bool reports = false,
  String connectionType = 'usb',
}) =>
    {
      'id': id,
      'printer_name': name,
      'connection_type': connectionType,
      'paper_size': 'mm80',
      'is_default': 0,
      'is_enabled': enabled ? 1 : 0,
      'order_receipt_enabled': order ? 1 : 0,
      'kitchen_receipt_enabled': kitchen ? 1 : 0,
      'print_reports': reports ? 1 : 0,
    };

void seed(List<Map<String, dynamic>> rows) {
  SharedPreferences.setMockInitialValues({
    'printer_settings': jsonEncode(rows),
    'printer_settings_next_id': rows.length,
    'printer_receipt_flags_migrated': true,
  });
  PrinterService.instance.resetMigrationCache();
}

Future<void> pumpScreen(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1.0;
  // Tall, because the screen is a single scrolling column and every printer
  // adds four lines to it.
  tester.view.physicalSize = const Size(1500, 2400);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    const MaterialApp(home: Scaffold(body: PrintersScreen())),
  );
  await tester.pumpAndSettle();
}

/// The switches belonging to one printer, in row order: ACTIVE, then Order
/// Receipt, then Kitchen Receipt.
///
/// Scoped through the row's `Opacity` wrapper rather than any enclosing
/// Column. A printer's name is also printed in the coverage card at the top,
/// so a plain ancestor search matches two places on the screen — and the one
/// in the coverage card holds no switches at all.
List<Switch> switchesFor(WidgetTester tester, String printerName) {
  final row = find.ancestor(
    of: find.text(printerName),
    matching: find.byType(Opacity),
  );
  return tester
      .widgetList<Switch>(
        find.descendant(of: row.first, matching: find.byType(Switch)),
      )
      .toList();
}

void main() {
  group('one printer', () {
    testWidgets('draws an Order Receipt and a Kitchen Receipt switch',
        (tester) async {
      seed([printerRow(id: 1, name: 'Counter')]);
      await pumpScreen(tester);

      expect(find.text('ORDER ON'), findsOneWidget);
      expect(find.text('KITCHEN ON'), findsOneWidget);
      expect(find.textContaining('Prints: Order Receipt'), findsOneWidget);
    });

    testWidgets('draws Print Reports toggle and reflects report setting in summary', (tester) async {
      seed([
        printerRow(id: 1, name: 'Counter USB', reports: true),
        printerRow(id: 2, name: 'Kitchen USB', reports: false),
      ]);
      await pumpScreen(tester);

      expect(find.text('REPORTS ON'), findsOneWidget);
      expect(find.text('REPORTS OFF'), findsOneWidget);
      expect(find.textContaining('Reports'), findsOneWidget);
    });

    testWidgets('toggling Print Reports switches state', (tester) async {
      seed([printerRow(id: 1, name: 'Counter', reports: false)]);
      await pumpScreen(tester);

      expect(find.text('REPORTS OFF'), findsOneWidget);
      final switches = switchesFor(tester, 'Counter');
      // USB switches: [0] Active, [1] Order, [2] Kitchen, [3] Reports, [4] Label Printer
      expect(switches.length, 5);
      expect(switches[3].value, isFalse);

      await tester.tap(find.byWidget(switches[3]));
      await tester.pumpAndSettle();

      expect(find.text('REPORTS ON'), findsOneWidget);
    });

    testWidgets('an off toggle reads OFF, not merely unlit', (tester) async {
      seed([printerRow(id: 1, name: 'Counter', kitchen: false)]);
      await pumpScreen(tester);

      expect(find.text('ORDER ON'), findsOneWidget);
      // Two adjacent switches with no words are a guessing game, and getting
      // the kitchen one wrong is silent.
      expect(find.text('KITCHEN OFF'), findsOneWidget);
    });

    testWidgets('a printer set to print neither says so', (tester) async {
      seed([printerRow(id: 1, name: 'Counter', order: false, kitchen: false)]);
      await pumpScreen(tester);

      // Configured, listed, and receiving nothing — the state that is
      // otherwise completely silent.
      expect(find.text('Counter'), findsOneWidget);
      expect(find.text('Set up, but printing nothing.'), findsOneWidget);
    });

    testWidgets('an inactive printer says nothing prints on it', (tester) async {
      seed([printerRow(id: 1, name: 'Counter', enabled: false)]);
      await pumpScreen(tester);

      expect(
        find.text('Inactive — nothing prints on this machine.'),
        findsOneWidget,
      );
    });
  });

  group('several printers', () {
    testWidgets('each one gets its own pair of switches', (tester) async {
      seed([
        printerRow(id: 1, name: 'P1'),
        printerRow(id: 2, name: 'P2'),
        printerRow(id: 3, name: 'P3'),
        printerRow(id: 4, name: 'P4'),
        printerRow(id: 5, name: 'P5'),
      ]);
      await pumpScreen(tester);

      // Five printers, five of each label — nothing is shared or hard-coded.
      expect(find.text('ORDER ON'), findsNWidgets(5));
      expect(find.text('KITCHEN ON'), findsNWidgets(5));
    });

    testWidgets('the four spec configurations render side by side',
        (tester) async {
      seed([
        printerRow(id: 1, name: 'P1', order: true, kitchen: false),
        printerRow(id: 2, name: 'P2', order: false, kitchen: true),
        printerRow(id: 3, name: 'P3', order: true, kitchen: true),
        printerRow(id: 4, name: 'P4', order: false, kitchen: false),
      ]);
      await pumpScreen(tester);

      expect(find.text('ORDER ON'), findsNWidgets(2)); // P1, P3
      expect(find.text('ORDER OFF'), findsNWidgets(2)); // P2, P4
      expect(find.text('KITCHEN ON'), findsNWidgets(2)); // P2, P3
      expect(find.text('KITCHEN OFF'), findsNWidgets(2)); // P1, P4
    });
  });

  group('toggling', () {
    testWidgets('switching one printer off leaves the others alone',
        (tester) async {
      seed([
        printerRow(id: 1, name: 'P1'),
        printerRow(id: 2, name: 'P2'),
        printerRow(id: 3, name: 'P3'),
      ]);
      await pumpScreen(tester);

      // P1's Order Receipt switch: index 1, after its ACTIVE switch.
      final target = switchesFor(tester, 'P1')[1];
      target.onChanged!(false);
      await tester.pumpAndSettle();

      final service = PrinterService.instance;
      expect((await service.getById(1))!.orderReceiptEnabled, isFalse);
      // The whole point of the setting.
      expect((await service.getById(2))!.orderReceiptEnabled, isTrue);
      expect((await service.getById(3))!.orderReceiptEnabled, isTrue);
    });

    testWidgets('switching Kitchen off leaves Order on for the same printer',
        (tester) async {
      seed([printerRow(id: 1, name: 'Counter')]);
      await pumpScreen(tester);

      // Index 2 is the Kitchen Receipt switch.
      switchesFor(tester, 'Counter')[2].onChanged!(false);
      await tester.pumpAndSettle();

      final printer = await PrinterService.instance.getById(1);
      expect(printer!.kitchenReceiptEnabled, isFalse);
      expect(printer.orderReceiptEnabled, isTrue);
    });

    testWidgets('the change is visible without a reload', (tester) async {
      seed([printerRow(id: 1, name: 'Counter')]);
      await pumpScreen(tester);

      switchesFor(tester, 'Counter')[2].onChanged!(false);
      await tester.pumpAndSettle();

      expect(find.text('KITCHEN OFF'), findsOneWidget);
      expect(find.textContaining('Prints: Order Receipt'), findsOneWidget);
    });

    testWidgets('draws Print Reports toggle and reflects report setting in summary', (tester) async {
      seed([
        printerRow(id: 1, name: 'Counter USB', reports: true),
        printerRow(id: 2, name: 'Kitchen USB', reports: false),
      ]);
      await pumpScreen(tester);

      expect(find.text('REPORTS ON'), findsOneWidget);
      expect(find.text('REPORTS OFF'), findsOneWidget);
      expect(find.textContaining('Reports'), findsOneWidget);
    });

    testWidgets('toggling Print Reports switches state', (tester) async {
      seed([printerRow(id: 1, name: 'Counter', reports: false)]);
      await pumpScreen(tester);

      expect(find.text('REPORTS OFF'), findsOneWidget);
      final switches = switchesFor(tester, 'Counter');
      // USB switches: [0] Active, [1] Order, [2] Kitchen, [3] Reports, [4] Label Printer
      expect(switches.length, 5);
      expect(switches[3].value, isFalse);

      await tester.tap(find.byWidget(switches[3]));
      await tester.pumpAndSettle();

      expect(find.text('REPORTS ON'), findsOneWidget);
    });

    testWidgets('LAN printers do NOT display Label Printer toggle and keep 4 switches',
        (tester) async {
      PrinterSqlite.useInMemoryOnlyForTests = true;
      await PrinterSqlite.instance.resetForTests();
      PrinterService.instance.client = MockClient(
        (_) async => http.Response('{"printer_groups": []}', 200),
      );
      seed([
        printerRow(
          id: 1,
          name: 'Counter LAN',
          connectionType: 'lan',
          reports: false,
        ),
      ]);
      await pumpScreen(tester);

      expect(find.text('Label Printer'), findsNothing);
      final switches = switchesFor(tester, 'Counter LAN');
      // LAN switches remain unchanged: [0] Active, [1] Order, [2] Kitchen, [3] Reports
      expect(switches.length, 4);
    });

    testWidgets('an inactive printer can still be configured', (tester) async {
      // Setting a machine up before plugging it in must not require switching
      // it on first.
      seed([printerRow(id: 1, name: 'Counter', enabled: false)]);
      await pumpScreen(tester);

      switchesFor(tester, 'Counter')[2].onChanged!(false);
      await tester.pumpAndSettle();

      expect((await PrinterService.instance.getById(1))!.kitchenReceiptEnabled,
          isFalse);
    });
  });

  group('receipt coverage card', () {
    testWidgets('names the printers each document is going to', (tester) async {
      seed([
        printerRow(id: 1, name: 'Counter', order: true, kitchen: false),
        printerRow(id: 2, name: 'Pass', order: false, kitchen: true),
      ]);
      await pumpScreen(tester);

      expect(find.textContaining('${ReceiptRole.orderReceipt.label}  →'),
          findsOneWidget);
      expect(find.textContaining('${ReceiptRole.kitchenReceipt.label}  →'),
          findsOneWidget);
    });

    testWidgets('warns when a document has nowhere to print', (tester) async {
      // The state a till otherwise discovers at the worst possible moment.
      seed([printerRow(id: 1, name: 'Counter', kitchen: false)]);
      await pumpScreen(tester);

      expect(
        find.text('Nothing — no printer is set to print this.'),
        findsOneWidget,
      );
    });

    testWidgets('separates "nobody takes it" from "they are switched off"',
        (tester) async {
      seed([printerRow(id: 1, name: 'Counter', enabled: false)]);
      await pumpScreen(tester);

      // Both documents are configured here, so the reason is the device
      // switch — a machine somebody forgot to turn back on, not a decision.
      expect(find.textContaining('Counter is inactive.'), findsNWidgets(2));
    });
  });
}
