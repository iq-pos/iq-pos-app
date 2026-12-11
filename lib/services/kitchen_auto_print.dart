import 'dart:async';

import 'dine_in_kitchen_auto_print.dart';
import 'quick_sale_kitchen_auto_print.dart';

/// Facade for kitchen auto-printing services on the Primary Terminal.
///
/// Delegates to two dedicated, isolated services:
/// - [DineInKitchenAutoPrint] handles Dine-In orders via incremental delta claims (`claimKitchenBatch`).
/// - [QuickSaleKitchenAutoPrint] handles Quick Sale orders via single-ticket claims (`claimKitchenPrint`).
class KitchenAutoPrint {
  KitchenAutoPrint._();
  static final KitchenAutoPrint instance = KitchenAutoPrint._();

  bool get isRunning =>
      DineInKitchenAutoPrint.instance.isRunning ||
      QuickSaleKitchenAutoPrint.instance.isRunning;

  /// Begins watching the live order feed for both Dine-In and Quick Sale orders.
  void start() {
    DineInKitchenAutoPrint.instance.start();
    QuickSaleKitchenAutoPrint.instance.start();
  }

  Future<void> stop() async {
    await DineInKitchenAutoPrint.instance.stop();
    await QuickSaleKitchenAutoPrint.instance.stop();
  }
}
