// ══════════════════════════════════════════════════════
//  RECEIPT ROLES
//
//  The two documents the POS prints, and where they go.
//
//  Every printer carries its own pair of switches — one for the customer
//  receipt, one for the kitchen ticket — so a site with any number of printers
//  has that many independent pairs. When an order is placed, each configured
//  printer is asked about each document on its own:
//
//      Printer 1   Order ON   Kitchen OFF  →  receipt only
//      Printer 2   Order OFF  Kitchen ON   →  ticket only
//      Printer 3   Order ON   Kitchen ON   →  both
//      Printer 4   Order OFF  Kitchen OFF  →  nothing, but still configured
//
//  Deliberately not one "printing enabled" switch per printer. Folding the two
//  into one is what made turning off receipt paper also silence the kitchen,
//  which is the failure this exists to make impossible: every combination is
//  reachable on every machine, both off included.
// ══════════════════════════════════════════════════════

/// A document the POS prints.
enum ReceiptRole {
  /// The customer's copy, printed when an order is completed.
  orderReceipt,

  /// The kitchen's copy — the first ticket for an order, and the VOID / NEW
  /// PRODUCTS amendments after it.
  kitchenReceipt,
}

extension ReceiptRoleLabel on ReceiptRole {
  String get label => switch (this) {
        ReceiptRole.orderReceipt => 'Order Receipt',
        ReceiptRole.kitchenReceipt => 'Kitchen Receipt',
      };

  String get description => switch (this) {
        ReceiptRole.orderReceipt =>
          'The customer copy, with prices and totals. Prints when an order is '
              'completed.',
        ReceiptRole.kitchenReceipt =>
          'What to cook, with no prices. Prints on Kitchen In — the full order '
              'the first time, then only what changed.',
      };
}

/// The shape receipt routing used to be stored in, kept only so it can be read
/// once and thrown away.
///
/// Routing was a single table naming one printer per document. That is what
/// every existing install has on disk, and it is the only record of what those
/// tills were actually printing — so `PrinterService` reads it on first launch
/// after the upgrade and stamps the equivalent flags onto each printer.
///
/// Nothing writes this any more. It has no `toJson`, deliberately: a
/// round-trip would suggest it is still a live setting, and the migration is
/// meant to happen exactly once.
class LegacyReceiptRouting {
  final bool orderReceiptEnabled;
  final int? orderReceiptPrinterId;
  final bool kitchenReceiptEnabled;
  final int? kitchenReceiptPrinterId;

  const LegacyReceiptRouting({
    this.orderReceiptEnabled = true,
    this.orderReceiptPrinterId,
    this.kitchenReceiptEnabled = true,
    this.kitchenReceiptPrinterId,
  });

  bool enabledFor(ReceiptRole role) => switch (role) {
        ReceiptRole.orderReceipt => orderReceiptEnabled,
        ReceiptRole.kitchenReceipt => kitchenReceiptEnabled,
      };

  int? printerIdFor(ReceiptRole role) => switch (role) {
        ReceiptRole.orderReceipt => orderReceiptPrinterId,
        ReceiptRole.kitchenReceipt => kitchenReceiptPrinterId,
      };

  /// Whether [printer] was the one this document went to.
  bool routedTo(ReceiptRole role, int printerId) =>
      enabledFor(role) && printerIdFor(role) == printerId;

  factory LegacyReceiptRouting.fromJson(Map<String, dynamic> json) {
    int? id(dynamic v) {
      if (v == null) return null;
      if (v is int) return v;
      return int.tryParse(v.toString());
    }

    bool flag(dynamic v, {bool fallback = true}) {
      if (v is bool) return v;
      if (v is num) return v != 0;
      if (v is String) return v == '1' || v.toLowerCase() == 'true';
      return fallback;
    }

    return LegacyReceiptRouting(
      orderReceiptEnabled: flag(json['order_receipt_enabled']),
      orderReceiptPrinterId: id(json['order_receipt_printer_id']),
      kitchenReceiptEnabled: flag(json['kitchen_receipt_enabled']),
      kitchenReceiptPrinterId: id(json['kitchen_receipt_printer_id']),
    );
  }
}
