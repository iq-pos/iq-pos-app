import 'dart:async';

import 'package:flutter/material.dart';

import '../models/barcode_scanner_model.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../state/stock_store.dart';
import 'barcode_scanner_service.dart';
import 'product_lookup_service.dart';

// ══════════════════════════════════════════════════════
//  BARCODE → CART
//
//  The scan-to-cart half of the pipeline, in one place.
//
//      BarcodeScanEvent ──▶ ProductLookupService ──▶ product
//                                                      │
//                                    ┌─────────────────┴─────────────────┐
//                                    ▼                                   ▼
//                            Dine-In table cart                  Quick Sale cart
//
//  Dine-In and Quick Sale differ in where a line is stored and in whether a
//  cart is even open — not in what a scan means. Everything that is the same
//  for both lives here: looking the barcode up, refusing an unsellable dish,
//  saying "Product Not Found", and handing the product to whichever
//  add-to-cart the screen already uses for a tap on a product card.
//
//  Routing through the screen's existing tap handler is the important part. It
//  is what keeps a scanned dish with modifiers opening the modifier popup, a
//  scanned combo following the combo flow, and a second scan of the same item
//  topping up the line instead of adding a duplicate row — all of which the
//  screens already do correctly and none of which a scanner should be allowed
//  to bypass.
// ══════════════════════════════════════════════════════

mixin BarcodeScanCartMixin<T extends StatefulWidget> on State<T> {
  StreamSubscription<BarcodeScanEvent>? _barcodeSub;

  /// In-flight barcodes, so holding the trigger down on one item cannot start
  /// two lookups and add it twice.
  final Set<String> _pendingBarcodes = {};

  // ── What the screen must supply ─────────────────────

  /// Whether a scan can be acted on right now.
  ///
  /// Dine-In answers false with no table open — there is nowhere to put the
  /// item, and silently dropping the scan would look like the scanner is
  /// broken.
  bool get canAcceptScan => true;

  /// Message shown when a scan arrives and [canAcceptScan] is false.
  String get scanRejectedMessage => 'Open a cart before scanning.';

  /// Hands a resolved product to the screen's normal add-to-cart path — the
  /// same one a tap on the product card takes.
  void addScannedProductToCart(ProductModel product);

  /// Hands a resolved product AND optional [matchedVariation] (when a variation's
  /// own SKU or barcode was scanned) to the screen. Defaults to
  /// [addScannedProductToCart] for callers without variation awareness.
  void addScannedVariationToCart(
    ProductModel product,
    ProductVariationModel? variation,
  ) =>
      addScannedProductToCart(product);

  /// Screen-specific feedback. Both screens already own a snack bar.
  void showScanMessage(String message, {bool isError = false});

  /// The screen's product-search field, when it has one.
  ///
  /// A scanner is a keyboard: if the cashier happens to have left the search
  /// box focused, the barcode is typed into it as well as being read here. The
  /// mixin strips it back out afterwards so the menu is not left filtered down
  /// to nothing by an invisible number.
  TextEditingController? get scanSearchController => null;

  /// Called after [scanSearchController]'s text was cleaned up, so the screen
  /// can bring its own query state back in step.
  void onScanSearchQueryChanged(String query) {}

  // ── Lifecycle ───────────────────────────────────────

  /// Subscribes this screen to scans. Call from `initState`.
  void startBarcodeScanning() {
    _barcodeSub ??= BarcodeScannerService.instance.scans.listen(_handleScan);
  }

  /// Call from `dispose`.
  void stopBarcodeScanning() {
    _barcodeSub?.cancel();
    _barcodeSub = null;
    _pendingBarcodes.clear();
  }

  // ── Scan handling ───────────────────────────────────

  Future<void> _handleScan(BarcodeScanEvent event) async {
    if (!mounted) return;

    final barcode = event.barcode;

    // Cleared before any early return: the digits are in the search box either
    // way, and leaving them there filters the menu to nothing.
    _stripBarcodeFromSearch(barcode);

    if (!canAcceptScan) {
      showScanMessage(scanRejectedMessage, isError: true);
      return;
    }

    if (!_pendingBarcodes.add(barcode)) return;

    try {
      final result = await ProductLookupService.instance.findByBarcode(barcode);
      if (!mounted) return;

      if (result.hasError) {
        // Not reported as "not found": the barcode may be perfectly good, and
        // sending the cashier off to create a product would be wrong advice.
        showScanMessage(result.error!, isError: true);
        return;
      }

      if (result.isNotFound) {
        showScanMessage(
          'Product Not Found — scanned barcode $barcode could not be matched '
          'to an existing product.',
          isError: true,
        );
        return;
      }

      final product = result.product!;
      final matchedVar = result.matchedVariation;

      // Check matched variation sellability before general product sellability
      // using live centralized `stocks` availability.
      if (matchedVar != null &&
          !StockStore.instance.isProductSellable(product, variation: matchedVar)) {
        showScanMessage(
          StockStore.instance.isProductOutOfStock(product, variation: matchedVar)
              ? '${product.name} (${matchedVar.displayLabel}) is out of stock.'
              : '${product.name} (${matchedVar.displayLabel}) is not currently active.',
          isError: true,
        );
        return;
      }

      // Checked here rather than left to the cart, which returns silently for
      // an unsellable product. A scan gives no other feedback, so without this
      // the item just fails to appear and the gun looks broken.
      if (!StockStore.instance.isProductSellable(product)) {
        showScanMessage(
          StockStore.instance.isProductOutOfStock(product)
              ? '${product.name} is out of stock.'
              : '${product.name} is not currently on the menu.',
          isError: true,
        );
        return;
      }

      // Direct variation scans pass `matchedVar` straight into cart without
      // opening a variation selector popup; normal scans fall back to tap flow.
      addScannedVariationToCart(product, matchedVar);
    } finally {
      _pendingBarcodes.remove(barcode);
    }
  }

  /// Removes a just-scanned barcode from the search box.
  ///
  /// Only strips it from the end, and only when it is actually there: the
  /// cashier may have been typing a genuine search when the scan landed, and
  /// clearing the field outright would throw that away.
  void _stripBarcodeFromSearch(String barcode) {
    final controller = scanSearchController;
    if (controller == null) return;

    final text = controller.text;
    if (!text.endsWith(barcode)) return;

    final remaining = text.substring(0, text.length - barcode.length);
    controller.text = remaining;
    controller.selection =
        TextSelection.collapsed(offset: controller.text.length);
    onScanSearchQueryChanged(remaining);
  }
}
