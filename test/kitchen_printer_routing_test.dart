import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/models/printer_settings_model.dart';
import 'package:flutter_frontend/models/receipt_model.dart';
import 'package:flutter_frontend/models/receipt_routing_model.dart';
import 'package:flutter_frontend/services/printer_service.dart';

// ══════════════════════════════════════════════════════
//  PER-PRINTER RECEIPT TOGGLES
//
//  Every printer carries its own Order Receipt and Kitchen Receipt switch, so
//  a site with N printers has N independent pairs. The combination table is
//  the point of the whole thing: all four states are reachable on every
//  machine, changing one printer never touches another, and a document goes to
//  every printer set to take it rather than to one nominated winner.
// ══════════════════════════════════════════════════════

/// Seeds the printer list the service reads from SharedPreferences.
void seedPrinters(
  List<Map<String, dynamic>> rows, {
  Map<String, dynamic>? legacyRouting,
  bool migrated = true,
}) {
  SharedPreferences.setMockInitialValues({
    'printer_settings': jsonEncode(rows),
    'printer_settings_next_id': rows.length,
    if (legacyRouting != null) 'receipt_routing': jsonEncode(legacyRouting),
    // Most cases are about behaviour after the upgrade, so the migration is
    // marked done by default and only the migration group opts back in.
    if (migrated) 'printer_receipt_flags_migrated': true,
  });
  PrinterService.instance.resetMigrationCache();
}

Map<String, dynamic> printerRow({
  required int id,
  required String name,
  bool enabled = true,
  bool isDefault = false,
  bool order = true,
  bool kitchen = true,
}) =>
    {
      'id': id,
      'printer_name': name,
      'connection_type': 'usb',
      'paper_size': 'mm80',
      'is_default': isDefault ? 1 : 0,
      'is_enabled': enabled ? 1 : 0,
      'order_receipt_enabled': order ? 1 : 0,
      'kitchen_receipt_enabled': kitchen ? 1 : 0,
    };

Map<String, dynamic> legacyRoutingJson({
  bool order = true,
  int? orderPrinter,
  bool kitchen = true,
  int? kitchenPrinter,
}) =>
    {
      'order_receipt_enabled': order,
      'order_receipt_printer_id': orderPrinter,
      'kitchen_receipt_enabled': kitchen,
      'kitchen_receipt_printer_id': kitchenPrinter,
    };

const _order = ReceiptOrder(orderNumber: 'ORD-1', total: 100);
const _items = [
  ReceiptItem(cartItemId: 0, name: 'Tea', quantity: 1, lineTotal: 100),
];

ReceiptData _doc(PrintDocument document) => ReceiptData(
      order: _order,
      items: _items,
      document: document,
    );

Future<List<String>> namesFor(ReceiptRole role) async =>
    (await PrinterService.instance.printersForRole(role))
        .map((p) => p.printerName)
        .toList();

void main() {
  group('PrinterSettings receipt flags', () {
    test('the two switches are independent of each other', () {
      const both = PrinterSettings(id: 1, printerName: 'Counter');

      final kitchenOff = both.withRole(ReceiptRole.kitchenReceipt, false);

      expect(kitchenOff.kitchenReceiptEnabled, isFalse);
      // The whole reason these are two settings.
      expect(kitchenOff.orderReceiptEnabled, isTrue);
    });

    test('a new printer takes both documents', () {
      // The documented default for Add Printer.
      const fresh = PrinterSettings(id: 1, printerName: 'Counter');
      expect(fresh.prints(ReceiptRole.orderReceipt), isTrue);
      expect(fresh.prints(ReceiptRole.kitchenReceipt), isTrue);
    });

    test('printsNow separates "switched off" from "prints nothing"', () {
      const inactive = PrinterSettings(
        id: 1,
        printerName: 'Counter',
        isEnabled: false,
      );

      // Still configured for both — the configuration is not lost.
      expect(inactive.prints(ReceiptRole.orderReceipt), isTrue);
      // ...but nothing comes out while the machine is off.
      expect(inactive.printsNow(ReceiptRole.orderReceipt), isFalse);
    });

    test('survives a round trip through storage', () {
      const configured = PrinterSettings(
        id: 2,
        printerName: 'Pass',
        orderReceiptEnabled: false,
        kitchenReceiptEnabled: true,
      );

      final restored = PrinterSettings.fromJson(configured.toJson());
      expect(restored.orderReceiptEnabled, isFalse);
      expect(restored.kitchenReceiptEnabled, isTrue);
    });

    test('a printer predating the toggles takes both', () {
      final legacy = PrinterSettings.fromJson(const {
        'id': 1,
        'printer_name': 'Counter',
        'is_enabled': 1,
      });

      expect(legacy.orderReceiptEnabled, isTrue);
      expect(legacy.kitchenReceiptEnabled, isTrue);
    });

    test('the old print_kitchen_ticket flag still means what it meant', () {
      // Somebody deliberately excluded this machine from the kitchen. The
      // upgrade must not undo that.
      final legacy = PrinterSettings.fromJson(const {
        'id': 1,
        'printer_name': 'Counter',
        'is_enabled': 1,
        'print_kitchen_ticket': 0,
      });

      expect(legacy.kitchenReceiptEnabled, isFalse);
      expect(legacy.orderReceiptEnabled, isTrue);
    });
  });

  group('migration from the routing table', () {
    test('each printer inherits exactly what it was printing', () async {
      // Receipts went to the counter, tickets to the pass. After the upgrade
      // that has to still be true — not both documents on both machines.
      seedPrinters(
        [
          printerRow(id: 1, name: 'Counter'),
          printerRow(id: 2, name: 'Pass'),
        ],
        legacyRouting: legacyRoutingJson(orderPrinter: 1, kitchenPrinter: 2),
        migrated: false,
      );

      expect(await namesFor(ReceiptRole.orderReceipt), ['Counter']);
      expect(await namesFor(ReceiptRole.kitchenReceipt), ['Pass']);
    });

    test('a document that was switched off stays off everywhere', () async {
      seedPrinters(
        [
          printerRow(id: 1, name: 'Counter'),
          printerRow(id: 2, name: 'Pass'),
        ],
        legacyRouting: legacyRoutingJson(
          order: false,
          orderPrinter: 1,
          kitchenPrinter: 2,
        ),
        migrated: false,
      );

      expect(await namesFor(ReceiptRole.orderReceipt), isEmpty);
      expect(await namesFor(ReceiptRole.kitchenReceipt), ['Pass']);
    });

    test('one printer doing both keeps doing both', () async {
      seedPrinters(
        [printerRow(id: 1, name: 'Only printer')],
        legacyRouting: legacyRoutingJson(orderPrinter: 1, kitchenPrinter: 1),
        migrated: false,
      );

      expect(await namesFor(ReceiptRole.orderReceipt), ['Only printer']);
      expect(await namesFor(ReceiptRole.kitchenReceipt), ['Only printer']);
    });

    test('an install with no routing table keeps the defaults', () async {
      // Nothing to preserve, so both documents on every printer — the same
      // state a freshly added printer is in.
      seedPrinters(
        [printerRow(id: 1, name: 'Counter')],
        migrated: false,
      );

      expect(await namesFor(ReceiptRole.orderReceipt), ['Counter']);
      expect(await namesFor(ReceiptRole.kitchenReceipt), ['Counter']);
    });

    test('runs once — a later change is never re-stamped', () async {
      seedPrinters(
        // Somebody has since switched the counter on for kitchen tickets too.
        [printerRow(id: 1, name: 'Counter'), printerRow(id: 2, name: 'Pass')],
        legacyRouting: legacyRoutingJson(orderPrinter: 1, kitchenPrinter: 2),
        migrated: true,
      );

      // Re-migrating would take that back every launch, which is the kind of
      // bug nobody reports because it looks like somebody else changed it.
      expect(await namesFor(ReceiptRole.kitchenReceipt), ['Counter', 'Pass']);
    });

    test('the consumed routing table is removed', () async {
      seedPrinters(
        [printerRow(id: 1, name: 'Counter')],
        legacyRouting: legacyRoutingJson(orderPrinter: 1, kitchenPrinter: 1),
        migrated: false,
      );

      await PrinterService.instance.list();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('receipt_routing'), isNull);
    });
  });

  group('the four combinations, per printer', () {
    Future<void> seedOne({
      required bool order,
      required bool kitchen,
    }) async {
      seedPrinters([
        printerRow(id: 1, name: 'Counter', order: order, kitchen: kitchen),
      ]);
    }

    test('ON / ON — both documents print', () async {
      await seedOne(order: true, kitchen: true);

      expect(await namesFor(ReceiptRole.orderReceipt), ['Counter']);
      expect(await namesFor(ReceiptRole.kitchenReceipt), ['Counter']);
    });

    test('ON / OFF — the receipt prints, the kitchen does not', () async {
      await seedOne(order: true, kitchen: false);

      expect(await namesFor(ReceiptRole.orderReceipt), ['Counter']);
      // Not "no printer available" — the printer is right there and perfectly
      // healthy. It must not be handed the ticket at all.
      expect(await namesFor(ReceiptRole.kitchenReceipt), isEmpty);
    });

    test('OFF / ON — the kitchen prints, the receipt does not', () async {
      await seedOne(order: false, kitchen: true);

      expect(await namesFor(ReceiptRole.orderReceipt), isEmpty);
      expect(await namesFor(ReceiptRole.kitchenReceipt), ['Counter']);
    });

    test('OFF / OFF — the printer stays configured and receives nothing',
        () async {
      await seedOne(order: false, kitchen: false);

      expect(await namesFor(ReceiptRole.orderReceipt), isEmpty);
      expect(await namesFor(ReceiptRole.kitchenReceipt), isEmpty);
      // Still on the list: it was disabled for receipts, not deleted.
      expect((await PrinterService.instance.list()).length, 1);
    });

    test('a document nothing prints refuses the job rather than printing',
        () async {
      await seedOne(order: true, kitchen: false);

      final ticket = await PrinterService.instance
          .printKitchenReceipt(_doc(PrintDocument.kitchenTicket));

      expect(ticket.success, isFalse);
      expect(ticket.error, contains('Off'));
    });
  });

  group('four printers, four configurations, one order', () {
    // The worked example from the spec: every combination side by side.
    Future<void> seedFour() async {
      seedPrinters([
        printerRow(id: 1, name: 'P1', order: true, kitchen: false),
        printerRow(id: 2, name: 'P2', order: false, kitchen: true),
        printerRow(id: 3, name: 'P3', order: true, kitchen: true),
        printerRow(id: 4, name: 'P4', order: false, kitchen: false),
      ]);
    }

    test('the receipt fans out to every printer set to take one', () async {
      await seedFour();
      expect(await namesFor(ReceiptRole.orderReceipt), ['P1', 'P3']);
    });

    test('the ticket fans out independently', () async {
      await seedFour();
      expect(await namesFor(ReceiptRole.kitchenReceipt), ['P2', 'P3']);
    });

    test('the printer with both off appears in neither list', () async {
      await seedFour();
      expect(await namesFor(ReceiptRole.orderReceipt), isNot(contains('P4')));
      expect(await namesFor(ReceiptRole.kitchenReceipt), isNot(contains('P4')));
    });

    test('ten printers all take the receipt when all are set to', () async {
      // No fixed limit: the list is whatever is configured.
      seedPrinters([
        for (var i = 1; i <= 10; i++)
          printerRow(id: i, name: 'P${i.toString().padLeft(2, '0')}'),
      ]);

      expect((await namesFor(ReceiptRole.orderReceipt)).length, 10);
      expect((await namesFor(ReceiptRole.kitchenReceipt)).length, 10);
    });
  });

  group('setPrinterRole', () {
    test('writes only the named printer', () async {
      seedPrinters([
        printerRow(id: 1, name: 'Counter'),
        printerRow(id: 2, name: 'Pass'),
      ]);

      await PrinterService.instance
          .setPrinterRole(1, ReceiptRole.orderReceipt, false);

      // Printer 2 is untouched — the independence the setting exists for.
      expect(await namesFor(ReceiptRole.orderReceipt), ['Pass']);
      expect(await namesFor(ReceiptRole.kitchenReceipt), ['Counter', 'Pass']);
    });

    test('writes only the named document', () async {
      seedPrinters([printerRow(id: 1, name: 'Counter')]);

      await PrinterService.instance
          .setPrinterRole(1, ReceiptRole.kitchenReceipt, false);

      expect(await namesFor(ReceiptRole.orderReceipt), ['Counter']);
      expect(await namesFor(ReceiptRole.kitchenReceipt), isEmpty);
    });

    test('survives a reload', () async {
      seedPrinters([printerRow(id: 1, name: 'Counter')]);

      await PrinterService.instance
          .setPrinterRole(1, ReceiptRole.kitchenReceipt, false);

      // Read back through storage, which is what a restart does.
      final reloaded = await PrinterService.instance.getById(1);
      expect(reloaded!.kitchenReceiptEnabled, isFalse);
    });

    test('an unknown printer is reported, not silently ignored', () async {
      seedPrinters([printerRow(id: 1, name: 'Counter')]);

      final result = await PrinterService.instance
          .setPrinterRole(99, ReceiptRole.orderReceipt, false);

      expect(result.success, isFalse);
    });
  });

  group('deleting and editing', () {
    test('a deleted printer stops receiving its documents', () async {
      seedPrinters([
        printerRow(id: 1, name: 'Counter'),
        printerRow(id: 2, name: 'Pass'),
      ]);

      await PrinterService.instance.delete(2);

      expect(await namesFor(ReceiptRole.orderReceipt), ['Counter']);
      // And the survivor is entirely unaffected.
      expect(await namesFor(ReceiptRole.kitchenReceipt), ['Counter']);
    });

    test('editing a printer does not reset its toggles', () async {
      // The toggles live on the row, not in the edit form, so an unrelated
      // correction — a changed IP, a new logo — must not silently undo them.
      seedPrinters([printerRow(id: 1, name: 'Counter', kitchen: false)]);

      await PrinterService.instance.update(
        id: 1,
        printerName: 'Counter renamed',
        connectionType: 'usb',
      );

      final reloaded = await PrinterService.instance.getById(1);
      expect(reloaded!.printerName, 'Counter renamed');
      expect(reloaded.kitchenReceiptEnabled, isFalse);
      expect(reloaded.orderReceiptEnabled, isTrue);
    });

    test('a newly created printer takes both documents', () async {
      seedPrinters([]);

      await PrinterService.instance.create(
        printerName: 'Fresh',
        connectionType: 'usb',
      );

      expect(await namesFor(ReceiptRole.orderReceipt), ['Fresh']);
      expect(await namesFor(ReceiptRole.kitchenReceipt), ['Fresh']);
    });
  });

  group('the device switch overrides both toggles', () {
    test('an inactive printer prints neither document', () async {
      seedPrinters([printerRow(id: 1, name: 'Counter', enabled: false)]);

      expect(await namesFor(ReceiptRole.orderReceipt), isEmpty);
      expect(await namesFor(ReceiptRole.kitchenReceipt), isEmpty);
    });

    test('and its configuration is kept for when it comes back', () async {
      seedPrinters([
        printerRow(id: 1, name: 'Counter', enabled: false, kitchen: false),
      ]);

      final printer = await PrinterService.instance.getById(1);
      expect(printer!.orderReceiptEnabled, isTrue);
      expect(printer.kitchenReceiptEnabled, isFalse);
    });

    test('one printer going inactive leaves the others printing', () async {
      seedPrinters([
        printerRow(id: 1, name: 'Counter'),
        printerRow(id: 2, name: 'Pass'),
      ]);

      await PrinterService.instance.toggleEnabled(2, false);

      expect(await namesFor(ReceiptRole.orderReceipt), ['Counter']);
      expect(await namesFor(ReceiptRole.kitchenReceipt), ['Counter']);
    });
  });

  group('describeRole', () {
    test('names every printer a document is going to', () async {
      seedPrinters([
        printerRow(id: 1, name: 'Counter'),
        printerRow(id: 2, name: 'Pass'),
      ]);

      final text =
          await PrinterService.instance.describeRole(ReceiptRole.orderReceipt);
      expect(text, contains('Counter'));
      expect(text, contains('Pass'));
    });

    test('distinguishes "nobody takes this" from "they are switched off"',
        () async {
      seedPrinters([printerRow(id: 1, name: 'Counter', order: false)]);
      expect(
        await PrinterService.instance.describeRole(ReceiptRole.orderReceipt),
        contains('no printer is set to print this'),
      );

      seedPrinters([printerRow(id: 1, name: 'Counter', enabled: false)]);
      expect(
        await PrinterService.instance.describeRole(ReceiptRole.orderReceipt),
        contains('inactive'),
      );
    });

    test('says so when there are no printers at all', () async {
      seedPrinters([]);
      expect(
        await PrinterService.instance.describeRole(ReceiptRole.orderReceipt),
        contains('No printers'),
      );
    });
  });

  group('printReceipt dispatch', () {
    test('routes by document, so callers never name a printer', () async {
      // One printer, taking tickets only. A single call for each document has
      // to land on opposite answers with no other input.
      seedPrinters([
        printerRow(id: 1, name: 'Pass', order: false, kitchen: true),
      ]);

      final receipt = await PrinterService.instance
          .printReceipt(_doc(PrintDocument.receipt));
      expect(receipt.success, isFalse);
      expect(receipt.error, contains('Off'));

      // The kitchen document has a real printer, so this gets as far as the
      // hardware — which is absent under test, hence the failure. It is the
      // message that distinguishes the two: a refusal never reaches a printer.
      final ticket = await PrinterService.instance
          .printReceipt(_doc(PrintDocument.kitchenTicket));
      expect(ticket.error ?? '', isNot(contains('Off')));
      expect(ticket.error ?? '', contains('Pass'));
    });

    test('an unreachable printer is reported per machine', () async {
      // Both fail under test — no hardware — but the point is that both were
      // attempted rather than the first failure aborting the second.
      seedPrinters([
        printerRow(id: 1, name: 'Counter'),
        printerRow(id: 2, name: 'Pass'),
      ]);

      final receipt = await PrinterService.instance
          .printReceipt(_doc(PrintDocument.receipt));

      expect(receipt.success, isFalse);
      expect(receipt.error, contains('Counter'));
      expect(receipt.error, contains('Pass'));
    });
  });
}
