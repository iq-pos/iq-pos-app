import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../services/business_module_service.dart';
import '../models/category_model.dart';
import '../models/coupon_model.dart';
import '../models/modifier_model.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../models/tax_model.dart';
import '../models/product_modifier_model.dart';
import '../widgets/modifier_selection_dialogs.dart';
import '../services/barcode_cart_mixin.dart';
import '../services/settings_service.dart';
import '../state/product_catalog.dart';
import '../state/stock_store.dart';
import '../utils/cart_signature.dart';
import '../utils/order_pricing.dart';
import '../utils/proportional_price.dart';
import '../widgets/apply_coupon_dialog.dart';
import '../widgets/cart_quantity_dialog.dart';
import '../widgets/category_selector.dart';
import '../widgets/out_of_stock_overlay.dart';
import '../widgets/product_image.dart';
import '../widgets/product_search_bar.dart';
import '../widgets/variation_selection_dialog.dart';
import '../services/order_service.dart';
import '../services/post_payment_receipt_coordinator.dart';
import '../services/product_service.dart';
import '../services/receipt_auto_print.dart';
import '../models/receipt_model.dart';
import '../utils/api_error_helper.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/receipt_preview_dialog.dart';
import '../widgets/cart_item_note_dialog.dart';
import '../widgets/discount_dialog.dart';
import '../widgets/payment_method_dialog.dart';
import '../widgets/cash_float/register_closed_dialog.dart';
import '../widgets/customer_order_section.dart';
import '../widgets/order_completed_dialog.dart';
import '../widgets/product_sync_required_dialog.dart';
import '../widgets/quick_sale_dialogs.dart';
import '../widgets/smart_order_qr_dialog.dart';
import '../widgets/stock_validation_helper.dart';
import '../widgets/tax_breakdown_dialog.dart';

// ══════════════════════════════════════════════════════
//  CART ITEM MODEL
// ══════════════════════════════════════════════════════

class _CartItem {
  final ProductModel product;
  final ProductVariationModel? selectedVariation;
  int quantity;
  double customPrice;
  bool isPriceOverridden;
  List<ProductModifierModel> selectedModifiers;
  List<SelectedModifierEntry> modifierEntries;
  List<SelectedComboItemConfig> comboSelections;
  String? notes;
  double? originalBasePrice;
  double? adjustedBasePrice;
  List<SelectedModifierEntry>? originalModifierEntries;
  List<SelectedComboItemConfig>? originalComboSelections;
  List<ProductModifierModel>? originalLegacyModifiers;

  _CartItem({
    required this.product,
    this.selectedVariation,
    int quantity = 1,
    double? customPrice,
    this.isPriceOverridden = false,
    List<ProductModifierModel>? selectedModifiers,
    List<SelectedModifierEntry>? modifierEntries,
    List<SelectedComboItemConfig>? comboSelections,
    this.notes,
    this.originalBasePrice,
    this.adjustedBasePrice,
    this.originalModifierEntries,
    this.originalComboSelections,
    this.originalLegacyModifiers,
  }) : quantity = quantity,
       selectedModifiers = selectedModifiers ?? [],
       modifierEntries = List<SelectedModifierEntry>.from(modifierEntries ?? const []),
       comboSelections = List<SelectedComboItemConfig>.from(comboSelections ?? const []),
       customPrice =
           customPrice ??
           ((selectedVariation?.price ?? product.price) +
               ((modifierEntries != null && modifierEntries.isNotEmpty)
                   ? modifierEntries.fold(
                       0.0,
                       (sum, m) => sum + m.totalPerParentUnit,
                     )
                   : (comboSelections != null && comboSelections.isNotEmpty)
                       ? comboSelections.fold(
                           0.0,
                           (sum, c) => sum + c.modifiersTotal,
                         )
                       : (selectedModifiers ?? []).fold(
                           0.0,
                           (sum, m) => sum + m.price,
                         )));

  double get unitPrice => customPrice;
  double get total => roundMoney2(unitPrice * quantity);
  double get basePrice => selectedVariation?.price ?? product.price;
  double get effectiveOriginalBasePrice => originalBasePrice ?? basePrice;
  double get modifiersPerUnit {
    if (modifierEntries.isNotEmpty) {
      return modifierEntries.fold(0.0, (s, m) => s + m.totalPerParentUnit);
    }
    if (comboSelections.isNotEmpty) {
      return comboSelections.fold(0.0, (s, c) => s + c.modifiersTotal);
    }
    return selectedModifiers.fold(0.0, (s, m) => s + m.price);
  }

  List<ProportionalModInput> get originalProportionalModifiers {
    if (originalComboSelections != null && originalComboSelections!.isNotEmpty) {
      return [
        for (final ci in originalComboSelections!)
          for (final m in ci.selectedModifiers)
            ProportionalModInput(
              name: m.modifierName,
              originalUnitPrice: m.effectiveOriginalUnitPrice,
              quantity: m.quantity,
            ),
      ];
    }
    if (comboSelections.isNotEmpty) {
      return [
        for (final ci in comboSelections)
          for (final m in ci.selectedModifiers)
            ProportionalModInput(
              name: m.modifierName,
              originalUnitPrice: m.effectiveOriginalUnitPrice,
              quantity: m.quantity,
            ),
      ];
    }
    if (originalModifierEntries != null && originalModifierEntries!.isNotEmpty) {
      return [
        for (final m in originalModifierEntries!)
          ProportionalModInput(
            name: m.modifierName,
            originalUnitPrice: m.effectiveOriginalUnitPrice,
            quantity: m.quantity,
          ),
      ];
    }
    if (modifierEntries.isNotEmpty) {
      return [
        for (final m in modifierEntries)
          ProportionalModInput(
            name: m.modifierName,
            originalUnitPrice: m.effectiveOriginalUnitPrice,
            quantity: m.quantity,
          ),
      ];
    }
    final legacySrc = (originalLegacyModifiers != null &&
            originalLegacyModifiers!.isNotEmpty)
        ? originalLegacyModifiers!
        : selectedModifiers;
    if (legacySrc.isEmpty) return const [];
    final counts = <String, ({double price, int qty})>{};
    for (final m in legacySrc) {
      final prev = counts[m.name];
      counts[m.name] = (price: m.price, qty: (prev?.qty ?? 0) + 1);
    }
    return [
      for (final e in counts.entries)
        ProportionalModInput(
          name: e.key,
          originalUnitPrice: e.value.price,
          quantity: e.value.qty,
        ),
    ];
  }

  /// Captures immutable original prices on first override and distributes
  /// [newTotal] proportionally across the base product and all modifiers.
  void applyProportionalPrice(double newTotal) {
    if (quantity <= 0) return;
    originalBasePrice ??= basePrice;
    originalComboSelections ??= comboSelections
        .map(
          (ci) => ci.copyWith(
            selectedModifiers: ci.selectedModifiers
                .map((m) => m.copyWith(unitPrice: m.effectiveOriginalUnitPrice))
                .toList(),
          ),
        )
        .toList();
    originalModifierEntries ??= modifierEntries
        .map((m) => m.copyWith(unitPrice: m.effectiveOriginalUnitPrice))
        .toList();
    originalLegacyModifiers ??= selectedModifiers
        .map((m) => ProductModifierModel(id: m.id, productId: m.productId, name: m.name, price: m.price))
        .toList();

    final targetUnit = roundMoney2(newTotal / quantity);

    if (originalComboSelections!.isNotEmpty) {
      final flatInputs = <ProportionalModInput>[];
      for (final ci in originalComboSelections!) {
        for (final m in ci.selectedModifiers) {
          flatInputs.add(
            ProportionalModInput(
              name: m.modifierName,
              originalUnitPrice: m.effectiveOriginalUnitPrice,
              quantity: m.quantity,
            ),
          );
        }
      }
      final split = allocateProportionalItemPrice(
        originalBasePrice: originalBasePrice!,
        originalModifiers: flatInputs,
        targetUnitPrice: targetUnit,
      );
      var flatIdx = 0;
      comboSelections = [
        for (final ci in originalComboSelections!)
          ci.copyWith(
            selectedModifiers: [
              for (final m in ci.selectedModifiers)
                m.copyWith(
                  unitPrice: split.modifierUnitPrices[flatIdx++],
                  originalUnitPrice: m.effectiveOriginalUnitPrice,
                ),
            ],
          ),
      ];
      adjustedBasePrice = split.basePrice;
      customPrice = split.unitTotal;
    } else if (originalModifierEntries!.isNotEmpty) {
      final inputs = [
        for (final m in originalModifierEntries!)
          ProportionalModInput(
            name: m.modifierName,
            originalUnitPrice: m.effectiveOriginalUnitPrice,
            quantity: m.quantity,
          ),
      ];
      final split = allocateProportionalItemPrice(
        originalBasePrice: originalBasePrice!,
        originalModifiers: inputs,
        targetUnitPrice: targetUnit,
      );
      modifierEntries = [
        for (var i = 0; i < originalModifierEntries!.length; i++)
          originalModifierEntries![i].copyWith(
            unitPrice: split.modifierUnitPrices[i],
            originalUnitPrice: originalModifierEntries![i].effectiveOriginalUnitPrice,
          ),
      ];
      adjustedBasePrice = split.basePrice;
      customPrice = split.unitTotal;
    } else if (originalLegacyModifiers!.isNotEmpty) {
      final inputs = [
        for (final m in originalLegacyModifiers!)
          ProportionalModInput(
            name: m.name,
            originalUnitPrice: m.price,
            quantity: 1,
          ),
      ];
      final split = allocateProportionalItemPrice(
        originalBasePrice: originalBasePrice!,
        originalModifiers: inputs,
        targetUnitPrice: targetUnit,
      );
      selectedModifiers = [
        for (var i = 0; i < originalLegacyModifiers!.length; i++)
          ProductModifierModel(
            id: originalLegacyModifiers![i].id,
            productId: originalLegacyModifiers![i].productId,
            name: originalLegacyModifiers![i].name,
            price: split.modifierUnitPrices[i],
          ),
      ];
      adjustedBasePrice = split.basePrice;
      customPrice = split.unitTotal;
    } else {
      adjustedBasePrice = targetUnit;
      customPrice = targetUnit;
    }

    isPriceOverridden = true;
  }

  String get signature => cartSignatureV2(
        product: product,
        unitPrice: unitPrice,
        variationId: selectedVariation?.id,
        legacyModifiers: selectedModifiers,
        modifierEntries: modifierEntries,
        comboSelections: comboSelections,
        notes: notes,
      );
}

// ══════════════════════════════════════════════════════
//  QUICK SALE SCREEN
// ══════════════════════════════════════════════════════

class QuickSaleScreen extends StatefulWidget {
  const QuickSaleScreen({super.key});

  @override
  State<QuickSaleScreen> createState() => _QuickSaleScreenState();
}

class _QuickSaleScreenState extends State<QuickSaleScreen>
    with BarcodeScanCartMixin<QuickSaleScreen> {
  /// The menu comes from the shared catalogue, not from this screen.
  ///
  /// This used to hold `_allProducts` and fetch them in `initState`, which is
  /// why moving to Dine-In and back re-downloaded the whole thing. Now the
  /// screen subscribes and draws whatever the catalogue currently holds.
  final ProductCatalog _catalog = ProductCatalog.instance;

  /// Tax and column count, which are this screen's own settings rather than
  /// catalogue data. Tracked separately so a slow settings read cannot hold the
  /// products back, and a catalogue refresh cannot re-trigger a settings read.
  bool _settingsLoaded = false;

  String _selectedCategoryName = kAllCategories;
  final List<_CartItem> _cart = [];
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';

  List<CategoryModel> get _categories => _catalog.categories;

  // Configurable Grid Columns (3, 4, 5, 6, 7 per row)
  int _gridColumns = 4;
  bool _showProductImages = true;
  bool _showPrintQrInCart = true;

  // Order session number for Quick Sale
  String? _currentOrderNumber;
  bool _isPlacingOrder = false;

  void _ensureOrderNumber() {
    if (_currentOrderNumber == null) {
      final millis = DateTime.now().millisecondsSinceEpoch.toString();
      _currentOrderNumber = 'QS-${millis.substring(millis.length - 6)}';
    }
  }

  // Discount
  String _discountType = 'none'; // 'none' | 'fixed' | 'percentage'
  double _discountValue = 0.0;

  // Coupons (supports multiple coupons and same-coupon quantity stacking)
  List<AppliedCouponEntry> _appliedCoupons = [];

  // Customer Details (Walk-in by default)
  int? _customerId;
  String? _customerName;
  String? _customerPhone;
  double? _customerCredits;
  int? _customerPoints;

  // Tax from settings (active business/cart Tax Group or fallback single rate)
  double _taxPercentage = 0.0;
  TaxGroupModel? _activeTaxGroup;
  bool _productBasedTaxEnabled = false;
  List<TaxItemModel> _availableTaxes = const [];
  List<TaxGroupModel> _availableTaxGroups = const [];

  // Round-Off from settings
  bool _roundOffEnabled = true;
  String _roundOffType = 'Round Up';
  double _roundOffValue = 0.05;

  Timer? _servingScheduleTimer;
  int? _lastScheduleMinuteKey;

  int _minuteKey(DateTime dt) =>
      dt.year * 100000000 +
      dt.month * 1000000 +
      dt.day * 10000 +
      dt.hour * 100 +
      dt.minute;

  @override
  void initState() {
    super.initState();
    _catalog.addListener(_onCatalogChanged);
    StockStore.instance.addListener(_onCatalogChanged);
    StockStore.instance.loadFromSqlite();
    SettingsService.instance.syncRevision.addListener(_onSettingsSynced);
    SettingsService.instance.activeTaxGroupNotifier.addListener(_onActiveTaxGroupChanged);
    SettingsService.instance.productBasedTaxAllowedNotifier.addListener(_onProductTaxSettingsChanged);
    SettingsService.instance.productBasedTaxEnabledNotifier.addListener(_onProductTaxSettingsChanged);
    SettingsService.instance.taxesNotifier.addListener(_onProductTaxSettingsChanged);
    SettingsService.instance.taxGroupsNotifier.addListener(_onProductTaxSettingsChanged);
    // Cache-first, and a no-op once the catalogue is loaded. Navigating here
    // from Dine-In issues no request at all.
    _catalog.ensureLoaded();
    _loadScreenSettings();
    _lastScheduleMinuteKey = _minuteKey(DateTime.now());
    _servingScheduleTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      final minuteKey = _minuteKey(DateTime.now());
      if (minuteKey != _lastScheduleMinuteKey) {
        _lastScheduleMinuteKey = minuteKey;
        if (_catalog.products.any((p) => p.hasServingSchedule)) {
          setState(() {});
        }
      }
    });
    startBarcodeScanning();
  }

  void _onSettingsSynced() {
    _loadScreenSettings();
  }

  void _onActiveTaxGroupChanged() {
    if (!mounted) return;
    setState(() {
      _activeTaxGroup = SettingsService.instance.activeTaxGroupNotifier.value;
    });
  }

  void _onProductTaxSettingsChanged() {
    if (!mounted) return;
    setState(() {
      _productBasedTaxEnabled =
          SettingsService.instance.productBasedTaxEnabledSync;
      _availableTaxes = SettingsService.instance.cachedTaxes;
      _availableTaxGroups = SettingsService.instance.cachedTaxGroups;
    });
  }

  @override
  void dispose() {
    _servingScheduleTimer?.cancel();
    _catalog.removeListener(_onCatalogChanged);
    StockStore.instance.removeListener(_onCatalogChanged);
    SettingsService.instance.syncRevision.removeListener(_onSettingsSynced);
    SettingsService.instance.activeTaxGroupNotifier.removeListener(_onActiveTaxGroupChanged);
    SettingsService.instance.productBasedTaxAllowedNotifier.removeListener(_onProductTaxSettingsChanged);
    SettingsService.instance.productBasedTaxEnabledNotifier.removeListener(_onProductTaxSettingsChanged);
    SettingsService.instance.taxesNotifier.removeListener(_onProductTaxSettingsChanged);
    SettingsService.instance.taxGroupsNotifier.removeListener(_onProductTaxSettingsChanged);
    stopBarcodeScanning();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onCatalogChanged() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _reconcileCartWithCatalog();
        setState(() {});
      });
      return;
    }
    _reconcileCartWithCatalog();
    setState(() {});
  }

  void _reconcileCartWithCatalog() {
    final allMods = _catalog.modifiers;
    final allSets = _catalog.modifierSets;
    for (var idx = 0; idx < _cart.length; idx++) {
      final item = _cart[idx];
      final res = reconcileCartItemWithCatalog(
        product: item.product,
        selectedVariation: item.selectedVariation,
        modifierEntries: item.modifierEntries,
        comboSelections: item.comboSelections,
        legacyModifiers: item.selectedModifiers,
        currentCustomPrice: item.customPrice,
        allModifiers: allMods,
        allModifierSets: allSets,
        productLookup: _catalog.productById,
        isPriceOverridden: item.isPriceOverridden,
      );
      if (res.changed) {
        _cart[idx] = _CartItem(
          product: res.product,
          selectedVariation: res.selectedVariation,
          quantity: item.quantity,
          customPrice: res.customPrice,
          isPriceOverridden: item.isPriceOverridden,
          selectedModifiers: item.selectedModifiers,
          modifierEntries: res.modifierEntries,
          comboSelections: res.comboSelections,
          notes: item.notes,
          originalBasePrice: item.originalBasePrice,
          adjustedBasePrice: item.adjustedBasePrice,
          originalModifierEntries: item.originalModifierEntries,
          originalComboSelections: item.originalComboSelections,
          originalLegacyModifiers: item.originalLegacyModifiers,
        );
      }
    }
  }

  String? _findCartModifierError() {
    for (final item in _cart) {
      final err = validateCartItemModifiersAfterSync(
        product: item.product,
        modifierEntries: item.modifierEntries,
        comboSelections: item.comboSelections,
        getSetsForProduct: _catalog.getModifierSetsForProduct,
      );
      if (err != null) return err;
    }
    return null;
  }

  // ── BARCODE SCANNING ────────────────────────────────
  //
  // Quick Sale has no "open the cart" step, so every scan is actionable and
  // `canAcceptScan` keeps its default.

  /// Routed through the same handler a tap on a product card uses, so a
  /// scanned dish with modifiers still opens the modifier popup and a second
  /// scan of the same item raises the quantity on the existing line.
  @override
  void addScannedProductToCart(ProductModel product) =>
      _handleProductTap(product);

  @override
  void addScannedVariationToCart(
    ProductModel product,
    ProductVariationModel? variation,
  ) {
    if (variation != null) {
      final modifierSets = _catalog.getModifierSetsForProduct(product);
      if (modifierSets.isNotEmpty) {
        _openModifierSetsPopup(product, modifierSets, selectedVariation: variation);
      } else if (product.isModifier && product.modifiers.isNotEmpty) {
        _openModifierCustomizationPopup(product, selectedVariation: variation);
      } else {
        _addLineToCart(product, selectedVariation: variation);
      }
      return;
    }
    _handleProductTap(product);
  }

  @override
  TextEditingController? get scanSearchController => _searchCtrl;

  @override
  void onScanSearchQueryChanged(String query) {
    if (!mounted) return;
    setState(() => _searchQuery = query);
  }

  @override
  void showScanMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    _showSnackBar(message, isError: isError);
  }

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    if (isError &&
        ApiErrorToaster.showIfStandardFailure(context, message: message)) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor:
            isError ? AppConstants.posRed : AppConstants.posGreenDark,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _loadScreenSettings() async {
    final tax = await SettingsService.instance.getTaxPercentage();
    await SettingsService.instance.ensureMultiTaxCacheLoaded();
    final activeGroup = SettingsService.instance.getActiveTaxGroupSync();
    final pTaxEnabled = await SettingsService.instance.getProductBasedTaxEnabled();
    final localTaxes = await SettingsService.instance.getLocalTaxes();
    final localGroups = await SettingsService.instance.getLocalTaxGroups();
    final roundOff = await SettingsService.instance.getRoundOffSettings();
    final cols = await SettingsService.instance.getProductGridColumns();
    final showImages = await SettingsService.instance.getShowProductImages();
    final showQr = await SettingsService.instance.getShowPrintQrInCart();

    if (!mounted) return;

    setState(() {
      _taxPercentage = tax;
      _activeTaxGroup = activeGroup;
      _productBasedTaxEnabled =
          pTaxEnabled && SettingsService.instance.productBasedTaxAllowedSync;
      _availableTaxes = localTaxes;
      _availableTaxGroups = localGroups;
      _roundOffEnabled = roundOff.enabled;
      _roundOffType = roundOff.type;
      _roundOffValue = roundOff.value;
      _gridColumns = cols;
      _showProductImages = showImages;
      _showPrintQrInCart = showQr;
      _settingsLoaded = true;
    });
  }

  // ── COMPUTED TOTALS ──────────────────────────────────────────

  /// Filtering happens against the shared catalogue's in-memory index, never
  /// over the network — a shop with 5,000 products would otherwise pay a round
  /// trip per keystroke.
  List<ProductModel> get _filteredProducts => _catalog.filter(
    categoryName: _selectedCategoryName,
    query: _searchQuery,
  );

  double get _subtotal => _cart.fold(0.0, (s, i) => s + i.total);

  int get _totalQuantity => _cart.fold(0, (s, i) => s + i.quantity);

  List<OrderPricingItem> get _pricingItems {
    return _cart
        .map(
          (item) => OrderPricingItem.fromProduct(
            item.product,
            lineSubtotal: item.total,
            productBasedTaxEnabled: _productBasedTaxEnabled,
            availableTaxes: _availableTaxes,
            availableTaxGroups: _availableTaxGroups,
          ),
        )
        .toList();
  }

  OrderPricingBreakdown get _pricing => OrderPricing.computeTotals(
    subtotal: _subtotal,
    normalDiscountType: _discountType,
    normalDiscountValue: _discountValue,
    taxPercentage: _taxPercentage,
    taxGroup: _activeTaxGroup,
    coupons: _appliedCoupons,
    roundOffEnabled: _roundOffEnabled,
    roundOffType: _roundOffType,
    roundOffValue: _roundOffValue,
    items: _pricingItems,
    productBasedTaxEnabled: _productBasedTaxEnabled,
  );

  double get _discountAmount => _pricing.normalDiscountAmount;

  double get _couponDiscountAmount => _pricing.couponDiscountAmount;

  double get _taxableSubtotal => _pricing.taxableSubtotal;

  double get _taxAmount => _pricing.taxAmount;

  double get _totalIncludingGst => _pricing.totalIncludingGst;

  double get _grandTotal => _pricing.grandTotal;

  // ── COUPON REVALIDATION & ACTIONS ───────────────────────────

  bool _revalidateAppliedCoupon({bool showPopupOnInvalid = true}) {
    if (_appliedCoupons.isEmpty) return true;
    if (_cart.isEmpty) {
      setState(() => _appliedCoupons = []);
      return true;
    }

    final s = _subtotal;
    final q = _totalQuantity;
    final validList = <AppliedCouponEntry>[];
    final droppedNames = <String>[];
    CouponValidationResult? lastFailure;

    for (final entry in _appliedCoupons) {
      var candidateQty = entry.quantity < 1 ? 1 : entry.quantity;
      var matched = false;
      while (candidateQty >= 1) {
        final check = OrderPricing.validateCouponLocally(
          coupon: entry.coupon,
          subtotal: s,
          totalQuantity: q,
          normalDiscountType: _discountType,
          normalDiscountValue: _discountValue,
          existingCoupons: validList,
          targetQuantity: candidateQty,
          taxPercentage: _taxPercentage,
          taxGroup: _activeTaxGroup,
          items: _pricingItems,
          productBasedTaxEnabled: _productBasedTaxEnabled,
        );
        if (check.ok) {
          validList.add(entry.copyWith(quantity: candidateQty));
          matched = true;
          break;
        }
        lastFailure = check;
        candidateQty--;
      }
      if (!matched) {
        droppedNames.add(entry.couponName);
      }
    }

    final changed = droppedNames.isNotEmpty ||
        validList.length != _appliedCoupons.length ||
        Iterable.generate(validList.length).any(
          (i) => validList[i].quantity != _appliedCoupons[i].quantity,
        );
    if (changed) {
      setState(() => _appliedCoupons = validList);
    }

    if (droppedNames.isNotEmpty && showPopupOnInvalid && mounted && lastFailure != null) {
      showCouponValidationPopup(
        context,
        title: lastFailure.title,
        message: droppedNames.length == 1
            ? lastFailure.message
            : 'Removed invalid coupon(s): ${droppedNames.join(', ')}.',
      );
      return false;
    }
    return droppedNames.isEmpty;
  }

  Future<void> _openApplyCouponDialog() async {
    if (_cart.isEmpty) return;
    final chosen = await showApplyMultiCouponDialog(
      context,
      subtotal: _subtotal,
      totalQuantity: _totalQuantity,
      normalDiscountType: _discountType,
      normalDiscountValue: _discountValue,
      normalDiscountAmount: _discountAmount,
      taxPercentage: _taxPercentage,
      taxGroup: _activeTaxGroup,
      items: _pricingItems,
      initialCoupons: _appliedCoupons,
    );
    if (chosen != null && mounted) {
      setState(() => _appliedCoupons = chosen);
    }
  }

  // ── CART OPERATIONS ─────────────────────────────────────────

  void _handleProductTap(ProductModel product) {
    _onProductCardTapped(product);
  }

  Future<void> _onProductCardTapped(ProductModel product) async {
    ProductVariationModel? chosenVariation;
    if (product.hasVariationOptions) {
      chosenVariation = await VariationSelectionDialog.show(
        context,
        product: product,
        formatCurrency: formatCurrency,
      );
      if (chosenVariation == null || !mounted) return;
    }

    final modifierSets = _catalog.getModifierSetsForProduct(product);
    if (product.isCombo) {
      _openComboPopup(product);
    } else if (modifierSets.isNotEmpty) {
      _openModifierSetsPopup(
        product,
        modifierSets,
        selectedVariation: chosenVariation,
      );
    } else if (product.isModifier && product.modifiers.isNotEmpty) {
      _openModifierCustomizationPopup(
        product,
        selectedVariation: chosenVariation,
      );
    } else {
      _addLineToCart(product, selectedVariation: chosenVariation);
    }
  }

  Future<void> _openModifierSetsPopup(
    ProductModel product,
    List<ResolvedModifierSet> sets, {
    ProductVariationModel? selectedVariation,
  }) async {
    final displayProduct = selectedVariation != null
        ? product.copyWith(
            name: '${product.name} (${selectedVariation.displayLabel})',
            price: selectedVariation.price,
          )
        : product;
    final chosen = await ProductModifierSelectionDialog.show(
      context,
      product: displayProduct,
      modifierSets: sets,
      formatCurrency: formatCurrency,
    );
    if (chosen == null || !mounted) return;
    _addLineToCart(
      product,
      selectedVariation: selectedVariation,
      modifierEntries: chosen,
    );
  }

  void _addToCart(
    ProductModel product, [
    List<ProductModifierModel>? chosenModifiers,
    int quantity = 1,
    List<SelectedModifierEntry>? modifierEntries,
    List<SelectedComboItemConfig>? comboSelections,
    ProductVariationModel? selectedVariation,
  ]) {
    // Support named calls too cleanly via local alias wrapper below
    _addLineToCart(
      product,
      selectedVariation: selectedVariation,
      chosenModifiers: chosenModifiers,
      quantity: quantity,
      modifierEntries: modifierEntries,
      comboSelections: comboSelections,
    );
  }

  void _addLineToCart(
    ProductModel product, {
    ProductVariationModel? selectedVariation,
    List<ProductModifierModel>? chosenModifiers,
    int quantity = 1,
    List<SelectedModifierEntry>? modifierEntries,
    List<SelectedComboItemConfig>? comboSelections,
  }) {
    _ensureOrderNumber();
    if (!StockStore.instance.isProductSellable(product)) return;
    if (selectedVariation != null) {
      if (!StockStore.instance.isProductSellable(
        product,
        variation: selectedVariation,
      )) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              StockStore.instance.isProductOutOfStock(
                product,
                variation: selectedVariation,
              )
                  ? '${product.name} (${selectedVariation.displayLabel}) is out of stock.'
                  : '${product.name} (${selectedVariation.displayLabel}) is inactive.',
            ),
            backgroundColor: Colors.red.shade700,
            duration: const Duration(seconds: 2),
          ),
        );
        return;
      }
      if (selectedVariation.trackStock) {
        final currentInCart = _getVariationQty(product.id, selectedVariation.id);
        final maxAvailable = StockStore.instance.effectiveAvailableStock(
              product,
              variation: selectedVariation,
            ) ??
            0;
        if (currentInCart + quantity > maxAvailable) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Cannot add more "${product.name} (${selectedVariation.displayLabel})". Only $maxAvailable available in stock ($currentInCart already in cart).',
              ),
              backgroundColor: Colors.red.shade700,
              duration: const Duration(seconds: 2),
            ),
          );
          return;
        }
      }
    } else if (product.trackStock) {
      final currentInCart = _getQty(product.id);
      final maxAvailable =
          StockStore.instance.effectiveAvailableStock(product) ?? 0;
      if (currentInCart + quantity > maxAvailable) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Cannot add more "${product.name}". Only $maxAvailable available in stock ($currentInCart already in cart).',
            ),
            backgroundColor: Colors.red.shade700,
            duration: const Duration(seconds: 2),
          ),
        );
        return;
      }
    }
    setState(() {
      final incoming = _CartItem(
        product: product,
        selectedVariation: selectedVariation,
        quantity: quantity,
        selectedModifiers:
            chosenModifiers ??
            ((modifierEntries == null && product.isModifier)
                ? List.from(product.modifiers)
                : []),
        modifierEntries: modifierEntries,
        comboSelections: comboSelections,
      );

      final idx = _cart.indexWhere((c) => c.signature == incoming.signature);
      if (idx >= 0) {
        _cart[idx].quantity += quantity;
      } else {
        _cart.add(incoming);
      }
    });
    _revalidateAppliedCoupon();
  }

  /// Tops up one cart line.
  ///
  /// Line-based, not product-based: with two configurations of the same product
  /// in the cart, "+" on the second row must grow that row rather than the
  /// first one — or add a third row at the default configuration.
  void _incrementLine(_CartItem item) {
    if (!StockStore.instance.isProductSellable(item.product)) return;
    final selVar = item.selectedVariation;
    if (selVar != null) {
      if (!StockStore.instance.isProductSellable(
        item.product,
        variation: selVar,
      )) {
        return;
      }
      if (selVar.trackStock) {
        final currentInCart = _getVariationQty(item.product.id, selVar.id);
        final maxAvailable = StockStore.instance.effectiveAvailableStock(
              item.product,
              variation: selVar,
            ) ??
            0;
        if (currentInCart + 1 > maxAvailable) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Cannot add more "${item.product.name} (${selVar.displayLabel})". Only $maxAvailable available in stock.',
              ),
              backgroundColor: Colors.red.shade700,
              duration: const Duration(seconds: 2),
            ),
          );
          return;
        }
      }
    } else if (item.product.trackStock) {
      final currentInCart = _getQty(item.product.id);
      final maxAvailable =
          StockStore.instance.effectiveAvailableStock(item.product) ?? 0;
      if (currentInCart + 1 > maxAvailable) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Cannot add more "${item.product.name}". Only $maxAvailable available in stock.',
            ),
            backgroundColor: Colors.red.shade700,
            duration: const Duration(seconds: 2),
          ),
        );
        return;
      }
    }
    setState(() => item.quantity++);
    _revalidateAppliedCoupon();
  }

  void _decrementLine(_CartItem item) {
    setState(() {
      if (item.quantity > 1) {
        item.quantity--;
      } else {
        _cart.remove(item);
      }
    });
    _revalidateAppliedCoupon();
  }

  void _removeLine(_CartItem item) {
    setState(() => _cart.remove(item));
    _revalidateAppliedCoupon();
  }

  int? _maxQtyForLine(_CartItem item) {
    if (!StockStore.instance.isProductSellable(item.product)) {
      return item.quantity;
    }
    final selVar = item.selectedVariation;
    if (selVar != null) {
      if (!StockStore.instance.isProductSellable(
        item.product,
        variation: selVar,
      )) {
        return item.quantity;
      }
      if (!selVar.trackStock) return null;
      final otherInCart = _getVariationQty(item.product.id, selVar.id) - item.quantity;
      final available = StockStore.instance.effectiveAvailableStock(
            item.product,
            variation: selVar,
          ) ??
          0;
      final remaining = available - otherInCart;
      return remaining > item.quantity ? remaining : item.quantity;
    }
    if (!item.product.trackStock) return null;
    final otherInCart = _getQty(item.product.id) - item.quantity;
    final available =
        StockStore.instance.effectiveAvailableStock(item.product) ?? 0;
    final remaining = available - otherInCart;
    return remaining > item.quantity ? remaining : item.quantity;
  }

  void _setLineQuantity(_CartItem item, int newQty) {
    if (newQty < 1) return;
    if (newQty > item.quantity) {
      if (!StockStore.instance.isProductSellable(item.product)) return;
      final selVar = item.selectedVariation;
      if (selVar != null) {
        if (!StockStore.instance.isProductSellable(
          item.product,
          variation: selVar,
        )) {
          return;
        }
        if (selVar.trackStock) {
          final otherInCart =
              _getVariationQty(item.product.id, selVar.id) - item.quantity;
          final maxAvailable = StockStore.instance.effectiveAvailableStock(
                item.product,
                variation: selVar,
              ) ??
              0;
          if (otherInCart + newQty > maxAvailable) {
            ScaffoldMessenger.of(context).hideCurrentSnackBar();
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Cannot add more "${item.product.name} (${selVar.displayLabel})". Only $maxAvailable available in stock.',
                ),
                backgroundColor: Colors.red.shade700,
                duration: const Duration(seconds: 2),
              ),
            );
            return;
          }
        }
      } else if (item.product.trackStock) {
        final otherInCart = _getQty(item.product.id) - item.quantity;
        final maxAvailable =
            StockStore.instance.effectiveAvailableStock(item.product) ?? 0;
        if (otherInCart + newQty > maxAvailable) {
          ScaffoldMessenger.of(context).hideCurrentSnackBar();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Cannot add more "${item.product.name}". Only $maxAvailable available in stock.',
              ),
              backgroundColor: Colors.red.shade700,
              duration: const Duration(seconds: 2),
            ),
          );
          return;
        }
      }
    }
    if (newQty == item.quantity) return;
    setState(() => item.quantity = newQty);
    _revalidateAppliedCoupon();
  }

  /// Quantity badge on a product card: the total across every configuration of
  /// that product, since the card represents the product, not one cart line.
  int _getQty(int id) =>
      _cart.where((i) => i.product.id == id).fold(0, (s, i) => s + i.quantity);

  int _getVariationQty(int productId, int variationId) => _cart
      .where(
        (i) => i.product.id == productId && i.selectedVariation?.id == variationId,
      )
      .fold(0, (s, i) => s + i.quantity);

  // ── MODIFIER CUSTOMIZATION POPUP ──
  void _openModifierCustomizationPopup(
    ProductModel product, {
    ProductVariationModel? selectedVariation,
  }) {
    // Track quantity per modifier name (default 1 for all modifiers)
    final Map<String, int> modQuantities = {
      for (var m in product.modifiers) m.name: 1,
    };

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setPopupState) {
          // Compute total price live: Base price + SUM(mod.price * modQuantity)
          double modTotal = 0.0;
          for (var mod in product.modifiers) {
            final qty = modQuantities[mod.name] ?? 0;
            modTotal += mod.price * qty;
          }
          final double totalPrice =
              (selectedVariation?.price ?? product.price) + modTotal;

          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            contentPadding: const EdgeInsets.all(24),
            title: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3E8FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.tune_rounded,
                    color: Color(0xFF8B5CF6),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Customize ${product.name}',
                        style: GoogleFonts.inter(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posTextDark,
                        ),
                      ),
                      Text(
                        'Adjust modifier quantities below:',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppConstants.posTextMedium,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 420,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'BASE PRICE: ${formatCurrency(selectedVariation?.price ?? product.price)}',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextMedium,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 280),
                    child: SingleChildScrollView(
                      child: Column(
                        children: product.modifiers.map((mod) {
                          final currentQty = modQuantities[mod.name] ?? 0;
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: 6,
                              horizontal: 4,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        mod.name,
                                        style: GoogleFonts.inter(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.black,
                                        ),
                                      ),
                                      Text(
                                        '+${formatCurrency(mod.price)} each',
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          color: const Color(0xFF8B5CF6),
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Row(
                                  children: [
                                    InkWell(
                                      onTap: () {
                                        setPopupState(() {
                                          if (currentQty > 0) {
                                            modQuantities[mod.name] =
                                                currentQty - 1;
                                          }
                                        });
                                      },
                                      borderRadius: BorderRadius.circular(8),
                                      child: Container(
                                        width: 32,
                                        height: 32,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF3F4F6),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          border: Border.all(
                                            color: const Color(0xFFE5E7EB),
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.remove,
                                          size: 16,
                                          color: AppConstants.posTextDark,
                                        ),
                                      ),
                                    ),
                                    Container(
                                      width: 36,
                                      alignment: Alignment.center,
                                      child: Text(
                                        '$currentQty',
                                        style: GoogleFonts.inter(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w800,
                                          color: currentQty > 0
                                              ? const Color(0xFF8B5CF6)
                                              : AppConstants.posTextMedium,
                                        ),
                                      ),
                                    ),
                                    InkWell(
                                      onTap: () {
                                        setPopupState(() {
                                          modQuantities[mod.name] =
                                              currentQty + 1;
                                        });
                                      },
                                      borderRadius: BorderRadius.circular(8),
                                      child: Container(
                                        width: 32,
                                        height: 32,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF3E8FF),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          border: Border.all(
                                            color: const Color(0xFFC4B5FD),
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.add,
                                          size: 16,
                                          color: Color(0xFF8B5CF6),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                  const Divider(height: 24, color: Color(0xFFF0F0F0)),
                  Row(
                    children: [
                      Text(
                        'Total Price:',
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posTextDark,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        formatCurrency(totalPrice),
                        style: GoogleFonts.inter(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posGreen,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(
                  'Cancel',
                  style: GoogleFonts.inter(color: AppConstants.posTextMedium),
                ),
              ),
              ElevatedButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  // Build selected modifiers list based on quantities
                  final List<ProductModifierModel> finalSelectedMods = [];
                  for (var mod in product.modifiers) {
                    final qty = modQuantities[mod.name] ?? 0;
                    for (int i = 0; i < qty; i++) {
                      finalSelectedMods.add(mod);
                    }
                  }
                  _addToCart(product, finalSelectedMods, 1, null, null, selectedVariation);
                },
                icon: const Icon(
                  Icons.add_shopping_cart_rounded,
                  size: 18,
                  color: Colors.white,
                ),
                label: Text(
                  'Add to Cart',
                  style: GoogleFonts.inter(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF8B5CF6),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openComboPopup(ProductModel product) async {
    final result = await ComboModifierSelectionDialog.show(
      context,
      comboProduct: product,
      resolveSetsForItem: _catalog.getModifierSetsForProduct,
      formatCurrency: formatCurrency,
    );
    if (result == null || !mounted) return;
    _addLineToCart(
      product,
      quantity: result.quantity,
      comboSelections: result.configs,
    );
  }

  // ══════════════════════════════════════════════════
  //  BUILD
  // ══════════════════════════════════════════════════

  /// No top bar: the screen opens straight onto the menu section — category
  /// filter, search, category tabs, product grid — with the cart alongside.
  @override
  Widget build(BuildContext context) {
    // Only a genuinely empty screen gets the spinner. A Refresh running over a
    // catalogue that is already here leaves the menu on screen and shows its
    // progress in the header button instead.
    if (!_settingsLoaded || _catalog.isInitialLoading) {
      return Container(
        color: AppConstants.posBackground,
        child: const Center(
          child: CircularProgressIndicator(color: AppConstants.posGreen),
        ),
      );
    }

    return Row(
      children: [
        // Menu section: 75% width.
        Expanded(
          flex: 60,
          child: Container(
            color: AppConstants.posBackground,
            child: Column(
              children: [
                _buildSearchBar(),
                _buildCategorySection(),
                Expanded(child: _buildProductGrid()),
              ],
            ),
          ),
        ),
        // Cart section: 35% width.
        Expanded(
          flex: 40,
          child: _buildCartPanel(),
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════
  //  SEARCH BAR — category dropdown + product search
  // ══════════════════════════════════════════════════

  /// Belongs to the menu section, not the page: it sits inside the product
  /// column so it never spans across the cart panel.
  Widget _buildSearchBar() {
    return ProductSearchBar(
      categories: _categories,
      selectedCategory: _selectedCategoryName,
      productCounts: _categoryCounts,
      onCategorySelected: (name) =>
          setState(() => _selectedCategoryName = name),
      controller: _searchCtrl,
      query: _searchQuery,
      onQueryChanged: (val) => setState(() => _searchQuery = val),
    );
  }

  // ── Category tabs ────────────────────────────────────────────

  Widget _buildCategorySection() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: CategoryCardsRow(
        categories: _categories,
        selected: _selectedCategoryName,
        productCounts: _categoryCounts,
        onSelected: (name) => setState(() => _selectedCategoryName = name),
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  PRODUCT GRID
  // ══════════════════════════════════════════════════

  /// Minimum tile width allowing up to 6 products per row on tablet screens.
  static const double _minTileWidthWithImages = 115;
  static const double _minTileWidthNoImages = 110;

  /// Product count per category name, for the dropdown's badges. Precomputed
  /// by the catalogue rather than recounted here on every frame.
  Map<String, int> get _categoryCounts => _catalog.categoryCounts;

  /// The configured column count, capped so tiles stay legible when the
  /// product area is narrow (small window, or the cart panel taking its share).
  int _effectiveColumns(double availableWidth) {
    final minWidth = _showProductImages ? _minTileWidthWithImages : _minTileWidthNoImages;
    final fits = ((availableWidth - 32) / minWidth).floor();
    return fits.clamp(1, _gridColumns);
  }

  Widget _buildProductGrid() {
    final products = _filteredProducts;
    if (products.isEmpty) {
      // An empty catalogue plus an error is a load that failed, not a shop with
      // nothing to sell. Saying "No products found" to a cashier whose network
      // is down sends them looking for the wrong problem.
      final failed = _catalog.products.isEmpty && _catalog.lastError != null;

      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              failed ? Icons.cloud_off_rounded : Icons.search_off_rounded,
              size: 48,
              color: const Color(0xFF9CA3AF),
            ),
            const SizedBox(height: 12),
            Text(
              failed ? 'Could not load products' : 'No products found',
              style: GoogleFonts.inter(
                fontSize: 15,
                color: AppConstants.posTextLight,
              ),
            ),
            if (failed) ...[
              const SizedBox(height: 6),
              Text(
                'Use Refresh in the header to try again.',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AppConstants.posTextLight,
                ),
              ),
            ],
          ],
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = _effectiveColumns(constraints.maxWidth);
        const double crossSpacing = 10.0;
        const double mainSpacing = 10.0;
        const double paddingTotal = 32.0; // 16px on left & right
        final double colWidth =
            (constraints.maxWidth - paddingTotal - ((cols - 1) * crossSpacing)) / cols;

        // When images are enabled:
        // Image is a 1:1 square of height colWidth.
        // Text area below receives dedicated vertical space so names and prices
        // are never clipped or hidden.
        // When images are disabled:
        // Maintains a 1:1 square aspect ratio (colWidth x colWidth) with clean vertical space.
        final double cardHeight = _showProductImages ? (colWidth + 68.0) : colWidth;
        final double childAspectRatio = colWidth / cardHeight;

        return GridView.builder(
          padding: const EdgeInsets.all(16),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            childAspectRatio: childAspectRatio,
            crossAxisSpacing: crossSpacing,
            mainAxisSpacing: mainSpacing,
          ),
          itemCount: products.length,
          itemBuilder: (_, i) => _buildProductCard(products[i]),
        );
      },
    );
  }

  Widget _buildProductCard(ProductModel product) {
    final qty = _getQty(product.id);
    final inCart = qty > 0;

    final bool hasModifierSets =
        _catalog.getModifierSetsForProduct(product).isNotEmpty ||
        (product.isModifier && product.modifiers.isNotEmpty);

    final Color cardBg = inCart
        ? Colors.white
        : product.isCombo
            ? const Color(0xFFFFFBEB)
            : hasModifierSets
                ? const Color(0xFFFAF5FF)
                : Colors.white;

    final Color borderColor = inCart
        ? AppConstants.posGreen
        : product.isCombo
            ? const Color(0xFFF59E0B)
            : hasModifierSets
                ? const Color(0xFF8B5CF6)
                : const Color(0xFFE5E7EB);

    final double borderWidth = (inCart || product.isCombo || hasModifierSets) ? 2.0 : 1.0;

    return OutOfStockOverlay(
      isOutOfStock: StockStore.instance.isProductOutOfStock(product),
      child: GestureDetector(
        onTap: () => _handleProductTap(product),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: borderColor,
              width: borderWidth,
            ),
            boxShadow: [
              BoxShadow(
                color: inCart
                    ? AppConstants.posGreen.withValues(alpha: 0.15)
                    : product.isCombo
                        ? const Color(0xFFF59E0B).withValues(alpha: 0.08)
                        : hasModifierSets
                            ? const Color(0xFF8B5CF6).withValues(alpha: 0.08)
                            : Colors.black.withValues(alpha: 0.04),
                blurRadius: inCart ? 8 : 4,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: _showProductImages
              ? _buildProductCardWithImage(product, qty, inCart)
              : _buildProductCardNoImage(product, qty, inCart),
        ),
      ),
    );
  }

  Widget _buildProductCardWithImage(ProductModel product, int qty, bool inCart) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1:1 Square Product Image area
        AspectRatio(
          aspectRatio: 1.0,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Container(
                decoration: const BoxDecoration(
                  color: Color(0xFFF8F9FA),
                  borderRadius: BorderRadius.vertical(
                    top: Radius.circular(11),
                  ),
                ),
                child: product.imageUrl != null && product.imageUrl!.isNotEmpty
                    ? ProductImage(
                        product: product,
                        fit: BoxFit.cover,
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(11),
                        ),
                        fallback: _emojiFallback(product.name),
                      )
                    : _emojiFallback(product.name),
              ),
              if (!product.isCombo &&
                      (product.hasVariationOptions ||
                          _catalog.getModifierSetsForProduct(product).isNotEmpty ||
                          (product.isModifier && product.modifiers.isNotEmpty)) ||
                  product.isCombo)
                Positioned(
                  top: 5,
                  left: 5,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: product.isCombo
                          ? const Color(0xFFF59E0B)
                          : product.hasVariationOptions
                              ? const Color(0xFF7C3AED)
                              : const Color(0xFF8B5CF6),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      product.isCombo
                          ? 'Combo'
                          : product.hasVariationOptions
                              ? '${product.variations.length} Vars'
                              : 'Modifiers',
                      style: GoogleFonts.inter(
                        fontSize: 8,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              if (inCart)
                Positioned(
                  top: 5,
                  right: 5,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppConstants.posGreen,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '$qty',
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        // Product name and price below image
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(7, 5, 7, 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  product.name,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                    height: 1.15,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      product.hasVariationOptions
                          ? (product.minVariationPrice == product.maxVariationPrice
                              ? formatCurrency(product.minVariationPrice)
                              : 'From ${formatCurrency(product.minVariationPrice)}')
                          : formatCurrency(product.price),
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posGreen,
                      ),
                    ),
                    if (!product.hasVariationOptions && product.trackStock)
                      Builder(
                        builder: (context) {
                          final cardStock = StockStore.instance
                                  .effectiveAvailableStock(product) ??
                              0;
                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: cardStock <= 5
                                  ? const Color(0xFFFEE2E2)
                                  : const Color(0xFFF3F4F6),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '$cardStock left',
                              style: GoogleFonts.inter(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                                color: cardStock <= 5
                                    ? Colors.red.shade700
                                    : AppConstants.posTextLight,
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildProductCardNoImage(ProductModel product, int qty, bool inCart) {
    return Padding(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Top Row: Badges & in-cart indicator
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!product.isCombo &&
                      (product.hasVariationOptions ||
                          _catalog.getModifierSetsForProduct(product).isNotEmpty ||
                          (product.isModifier && product.modifiers.isNotEmpty)) ||
                  product.isCombo)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: product.isCombo
                        ? const Color(0xFFF59E0B).withValues(alpha: 0.15)
                        : const Color(0xFF8B5CF6).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    product.isCombo
                        ? 'Combo'
                        : product.hasVariationOptions
                            ? '${product.variations.length} Vars'
                            : 'Modifiers',
                    style: GoogleFonts.inter(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w800,
                      color: product.isCombo
                          ? const Color(0xFFD97706)
                          : const Color(0xFF7C3AED),
                    ),
                  ),
                )
              else
                const SizedBox.shrink(),
              if (inCart)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                  decoration: BoxDecoration(
                    color: AppConstants.posGreen,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '$qty',
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
            ],
          ),

          // Center: Product Name (allows multiple lines cleanly without clipping)
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                product.name,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                  height: 1.25,
                ),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),

          // Bottom Row: Price & Stock
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                product.hasVariationOptions
                    ? (product.minVariationPrice == product.maxVariationPrice
                        ? formatCurrency(product.minVariationPrice)
                        : 'From ${formatCurrency(product.minVariationPrice)}')
                    : formatCurrency(product.price),
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posGreen,
                ),
              ),
              if (!product.hasVariationOptions && product.trackStock)
                Builder(
                  builder: (context) {
                    final cardStock =
                        StockStore.instance.effectiveAvailableStock(product) ?? 0;
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: cardStock <= 5
                            ? const Color(0xFFFEE2E2)
                            : const Color(0xFFF3F4F6),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '$cardStock left',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: cardStock <= 5
                              ? Colors.red.shade700
                              : AppConstants.posTextMedium,
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _emojiFallback(String name) {
    final n = name.toLowerCase();
    String emoji = '🍽️';
    if (n.contains('burger')) emoji = '🍔';
    if (n.contains('juice') || n.contains('drink') || n.contains('cola'))
      emoji = '🧃';
    if (n.contains('fries') || n.contains('fry')) emoji = '🍟';
    if (n.contains('combo') || n.contains('meal')) emoji = '🍱';
    if (n.contains('salad')) emoji = '🥗';
    if (n.contains('soup')) emoji = '🍜';
    if (n.contains('pasta')) emoji = '🍝';
    if (n.contains('taco')) emoji = '🌮';
    if (n.contains('sushi')) emoji = '🍣';
    return Center(child: Text(emoji, style: const TextStyle(fontSize: 38)));
  }

  // ══════════════════════════════════════════════════
  //  CART PANEL
  // ══════════════════════════════════════════════════

  void _showTakeawayQrDialog() async {
    final bizId = await SettingsService.resolveCurrentBusinessId();
    final baseUrl = await SettingsService.instance.getSmartOrderingBaseUrl();
    final defaultUrl = SettingsService.buildSmartOrderingUrl(
      baseUrl: baseUrl,
      mode: 'takeaway',
      businessId: bizId,
    );

    if (!mounted) return;
    SmartOrderQrDialog.show(
      context: context,
      title: 'Takeaway · Smart Ordering QR',
      subtitle: 'Scan to place online takeaway orders',
      fetchQr: () => SettingsService.instance.getSmartOrderQR(mode: 'takeaway', businessId: bizId),
      defaultUrl: defaultUrl,
      placardTitle: 'TAKEAWAY ORDER',
      placardSubtitle: 'Scan with your phone camera to order online',
      placardType: 'SMART ORDERING TAKEAWAY PLACARD',
      fileNamePrefix: 'takeaway-qr',
    );
  }

  Widget _buildCartPanel() {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(left: BorderSide(color: Color(0xFFF0F0F0))),
      ),
      child: Column(
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: AppConstants.posGreenLight,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.point_of_sale_rounded,
                    size: 18,
                    color: AppConstants.posGreen,
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Quick Sale Cart',
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Spacer(),
                if (_showPrintQrInCart && BusinessModuleService.instance.isSmartOrderingEnabled())
                  Tooltip(
                    message: 'Print Takeaway QR Code',
                    child: InkWell(
                      onTap: _showTakeawayQrDialog,
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppConstants.posBorderMedium),
                        ),
                        child: const Icon(
                          Icons.qr_code_2_rounded,
                          size: 18,
                          color: AppConstants.posGreenDark,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFF0F0F0)),

          // Cart items list
          Expanded(
            child: _cart.isEmpty
                ? _buildEmptyCart()
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: _cart.length,
                    separatorBuilder: (_, __) =>
                        const Divider(height: 1, color: Color(0xFFF8F8F8)),
                    itemBuilder: (_, i) => _buildCartItem(_cart[i]),
                  ),
          ),

          // Totals + Discount + Coupon + Place Order
          const Divider(height: 1, color: Color(0xFFF0F0F0)),
          Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Builder(
                builder: (_) {
                  final couponSummary =
                      CartCouponCategoryAmounts.fromPricing(_pricing);
                  return Column(
                    children: [
                      // formatCurrency throughout: the line totals above use it, so
                      // the summary has to agree or one panel shows two currencies.
                      _totalRow('Sub Total', formatCurrency(_subtotal)),
                      if (_discountAmount > 0) ...[
                        const SizedBox(height: 5),
                        _totalRow(
                          'Discount (${_discountType == 'fixed' ? '₹' : ''}${_discountValue.toStringAsFixed(1)}${_discountType == 'percentage' ? '%' : ''})',
                          '-${formatCurrency(_discountAmount)}',
                          textColor: AppConstants.posRed,
                        ),
                      ],
                      if (couponSummary.hasDiscount) ...[
                        const SizedBox(height: 5),
                        _totalRow(
                          'Coupon Discount',
                          '-${formatCurrency(couponSummary.discountTotal)}',
                          textColor: AppConstants.posRed,
                        ),
                      ],
                      if (_discountAmount > 0 ||
                          _pricing.hasBeforeGstCoupon ||
                          couponSummary.hasDiscount) ...[
                        const SizedBox(height: 5),
                        _totalRow(
                          'Taxable Subtotal',
                          formatCurrency(_taxableSubtotal),
                        ),
                      ],
                      const SizedBox(height: 5),
                      CartTaxSummaryRow(pricing: _pricing),
                      if (couponSummary.hasAfterGstSection) ...[
                        const SizedBox(height: 5),
                        _totalRow(
                          'Total Including GST',
                          formatCurrency(_totalIncludingGst),
                        ),
                        if (couponSummary.hasVoucher) ...[
                          const SizedBox(height: 5),
                          _totalRow(
                            'Coupon Voucher',
                            '-${formatCurrency(couponSummary.voucherTotal)}',
                            textColor: AppConstants.posRed,
                          ),
                        ],
                        if (couponSummary.hasPromo) ...[
                          const SizedBox(height: 5),
                          _totalRow(
                            'Coupon Promo',
                            '-${formatCurrency(couponSummary.promoTotal)}',
                            textColor: AppConstants.posRed,
                          ),
                        ],
                      ],
                      if (_pricing.hasRoundOff) ...[
                        const SizedBox(height: 5),
                        _totalRow(
                          'Total',
                          formatCurrency(_pricing.originalAmount),
                        ),
                        const SizedBox(height: 5),
                        _totalRow(
                          'Round-Off ($_roundOffType)',
                          _pricing.roundOffAmount > 0
                              ? '+${formatCurrency(_pricing.roundOffAmount)}'
                              : '-${formatCurrency(_pricing.roundOffAmount.abs())}',
                          textColor: _pricing.roundOffAmount > 0
                              ? AppConstants.posGreenDark
                              : AppConstants.posRed,
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: _DashedDivider(),
                        ),
                        _totalRow(
                          'Payable Amount',
                          formatCurrency(_pricing.payableAmount),
                          isTotal: true,
                        ),
                      ] else ...[
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: _DashedDivider(),
                        ),
                        _totalRow(
                          'Grand Total',
                          formatCurrency(_grandTotal),
                          isTotal: true,
                        ),
                      ],
                      const SizedBox(height: 10),

                  // Discount + Apply Coupon buttons
                  Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          onTap: _openDiscountDialog,
                          child: Container(
                            height: 44,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF3F4F6),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: const Color(0xFFE5E7EB),
                              ),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.local_offer_outlined,
                                  size: 17,
                                  color: AppConstants.posGreen,
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    _discountType != 'none'
                                        ? 'Discount: ${_discountType == 'fixed' ? '₹' : ''}${_discountValue.toStringAsFixed(1)}${_discountType == 'percentage' ? '%' : ''}'
                                        : 'Add Discount',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppConstants.posTextDark,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (_cart.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: GestureDetector(
                            onTap: _openApplyCouponDialog,
                            child: Container(
                              height: 44,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              decoration: BoxDecoration(
                                color: _appliedCoupons.isNotEmpty
                                    ? AppConstants.posGreenLight
                                    : const Color(0xFFF3F4F6),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: _appliedCoupons.isNotEmpty
                                      ? AppConstants.posGreen
                                      : const Color(0xFFE5E7EB),
                                ),
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(
                                    Icons.confirmation_number_outlined,
                                    size: 17,
                                    color: AppConstants.posGreen,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      _appliedCoupons.isNotEmpty
                                          ? (_appliedCoupons.fold<int>(0, (s, e) => s + e.quantity) > 1
                                              ? 'Change Coupon (${_appliedCoupons.fold<int>(0, (s, e) => s + e.quantity)})'
                                              : 'Change Coupon')
                                          : 'Apply Coupon',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: _appliedCoupons.isNotEmpty
                                            ? AppConstants.posGreenDark
                                            : AppConstants.posTextDark,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 10),

                  // Customer details section (Dotted Divider, Add Customer / Customer Details button, Customer Info / Walk-in)
                  CustomerOrderSection(
                    customerId: _customerId,
                    customerName: _customerName,
                    customerPhone: _customerPhone,
                    customerCredits: _customerCredits,
                    customerPoints: _customerPoints,
                    onCustomerChanged: (result) {
                      setState(() {
                        if (result.isRemoved) {
                          _customerId = null;
                          _customerName = null;
                          _customerPhone = null;
                          _customerCredits = null;
                          _customerPoints = null;
                        } else {
                          _customerId = result.id;
                          _customerName = result.name;
                          _customerPhone = result.phone;
                          _customerCredits = result.credits;
                          _customerPoints = result.points;
                        }
                      });
                    },
                  ),
                  // Place Order button (hidden only when cart is empty)
                  if (_cart.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    GestureDetector(
                      onTap: _handlePlaceOrder,
                      child: Container(
                        width: double.infinity,
                        height: 50,
                        decoration: BoxDecoration(
                          color: AppConstants.posGreen,
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: AppConstants.posGreen.withValues(alpha: 0.3),
                              blurRadius: 10,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                      child: Center(
                        child: Text(
                          'Place Order',
                          style: GoogleFonts.inter(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
        ],
      ),
    );
  }

  Widget _buildEmptyCart() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: const Color(0xFFF5F5F5),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(
              Icons.shopping_bag_outlined,
              size: 32,
              color: Color(0xFF9CA3AF),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Your cart is empty',
            style: GoogleFonts.inter(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppConstants.posTextDark,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Tap any product card to add to order',
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AppConstants.posTextLight,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openItemNoteEditor(_CartItem item) async {
    final result = await showItemNoteDialog(
      context,
      productName: item.product.name,
      initialNote: item.notes,
    );
    if (result == null || !mounted) return;
    setState(() {
      item.notes = normalizeItemNote(result);
    });
  }

  Future<void> _openItemNoteViewer(_CartItem item) async {
    final current = normalizeItemNote(item.notes);
    if (current == null) {
      await _openItemNoteEditor(item);
      return;
    }
    final shouldEdit = await showItemNoteViewDialog(
      context,
      productName: item.product.name,
      note: current,
    );
    if (shouldEdit == true && mounted) {
      await _openItemNoteEditor(item);
    }
  }

  Widget _buildCartItem(_CartItem item) {
    final cleanNote = normalizeItemNote(item.notes);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Name | Qty | Line total | Remove. Fixed-width controls keep rows
          // aligned down the cart and wrap cleanly below the name on narrow panes.
          CartItemHeaderRow(
            productName: item.product.name,
            onNameTap: () => _openItemNoteEditor(item),
            itemNote: cleanNote,
            onNoteTap: () => _openItemNoteViewer(item),
            controls: CartItemControls(
              productName: item.product.name,
              quantity: item.quantity,
              unitPrice: item.unitPrice,
              lineTotal: item.total,
              maxQuantity: _maxQtyForLine(item),
              onDecrement: () => _decrementLine(item),
              onIncrement: () => _incrementLine(item),
              onQuantityChanged: (newQty) => _setLineQuantity(item, newQty),
              originalBasePrice: item.effectiveOriginalBasePrice,
              proportionalModifiers: item.originalProportionalModifiers,
              onTotalChanged: (newTotal) {
                if (item.quantity <= 0) return;
                setState(() {
                  item.applyProportionalPrice(newTotal);
                });
                _revalidateAppliedCoupon();
              },
              onRemove: () => _removeLine(item),
            ),
          ),

          CartCustomizationLinesView(
            product: item.product,
            modifierEntries: item.modifierEntries,
            comboSelections: item.comboSelections,
            legacyModifiers: item.selectedModifiers,
            formatCurrency: formatCurrency,
          ),
          if (cleanNote != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: ItemNoteChip(
                note: cleanNote,
                compact: true,
                onTap: () => _openItemNoteViewer(item),
              ),
            ),
          if (item.selectedVariation != null &&
              item.selectedVariation!.displayLabel.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFF3E8FF),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: const Color(0xFFD8B4FE)),
                ),
                child: Text(
                  '${item.selectedVariation!.displayLabel}${item.selectedVariation!.sku.isNotEmpty ? '  •  SKU: ${item.selectedVariation!.sku}' : ''}',
                  style: GoogleFonts.inter(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF6B21A8),
                  ),
                ),
              ),
            ),
          if (_productBasedTaxEnabled && item.product.productTaxEnabled)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(color: const Color(0xFF6EE7B7)),
                ),
                child: Text(
                  'Product Tax: ${item.product.productTaxBadgeLabel}',
                  style: GoogleFonts.inter(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF047857),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _totalRow(
    String label,
    String value, {
    bool isTotal = false,
    Color? textColor,
  }) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: isTotal ? 16 : 13.5,
              fontWeight: isTotal ? FontWeight.w700 : FontWeight.w400,
              color:
                  textColor ??
                  (isTotal
                      ? AppConstants.posTextDark
                      : AppConstants.posTextMedium),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          style: GoogleFonts.inter(
            fontSize: isTotal ? 17.5 : 13.5,
            fontWeight: isTotal ? FontWeight.w800 : FontWeight.w600,
            color:
                textColor ??
                (isTotal
                    ? AppConstants.posTextDark
                    : AppConstants.posTextMedium),
          ),
        ),
      ],
    );
  }

  // ── DISCOUNT DIALOG ──────────────────────────────────────────

  void _openDiscountDialog() async {
    final result = await showDiscountDialog(
      context,
      currentType: _discountType,
      currentValue: _discountValue,
      subtotal: _subtotal,
    );

    if (result != null) {
      setState(() {
        if (result.remove || result.type == 'none' || result.value <= 0) {
          _discountType = 'none';
          _discountValue = 0.0;
        } else {
          _discountType = result.type;
          _discountValue = result.value;
        }
      });
      _revalidateAppliedCoupon();
    }
  }

  // ── HANDLE PLACE ORDER (Saves order to backend) ───────────────

  /// Snapshots the cart into printable receipt lines.
  ///
  /// Combo components and modifiers are named exactly as they are stored in
  /// `product_name`, so a receipt reprinted later from Sales History is
  /// identical to the one printed here.
  List<ReceiptItem> _buildReceiptItems() {
    final out = <ReceiptItem>[];
    for (var idx = 0; idx < _cart.length; idx++) {
      final i = _cart[idx];
      final combos = <ReceiptSubItem>[];
      final mods = <ReceiptSubItem>[];

      if (i.product.isCombo &&
          (i.comboSelections.isNotEmpty || i.product.comboItems.isNotEmpty)) {
        if (i.comboSelections.isNotEmpty) {
          for (var c = 0; c < i.comboSelections.length; c++) {
            final sel = i.comboSelections[c];
            final nestedMods = <ReceiptSubItem>[];
            for (var k = 0; k < sel.selectedModifiers.length; k++) {
              final m = sel.selectedModifiers[k];
              final label = m.quantity > 1
                  ? '${m.modifierName} x${m.quantity}'
                  : m.modifierName;
              nestedMods.add(
                ReceiptSubItem(
                  id: k,
                  name: label,
                  price: m.unitPrice * m.quantity,
                  quantity: m.quantity,
                ),
              );
            }
            combos.add(
              ReceiptSubItem(
                id: c,
                name: sel.includedProduct.name,
                modifiers: nestedMods,
              ),
            );
          }
        } else {
          for (var c = 0; c < i.product.comboItems.length; c++) {
            combos.add(ReceiptSubItem(id: c, name: i.product.comboItems[c].name));
          }
        }
      } else if (i.modifierEntries.isNotEmpty) {
        for (var k = 0; k < i.modifierEntries.length; k++) {
          final m = i.modifierEntries[k];
          final label = m.quantity > 1
              ? '${m.modifierName} (x${m.quantity})'
              : m.modifierName;
          mods.add(
            ReceiptSubItem(
              id: k,
              name: label,
              price: m.unitPrice * m.quantity,
              quantity: m.quantity,
            ),
          );
        }
      } else if (i.selectedModifiers.isNotEmpty) {
        final counts = <String, ({int qty, double totalPrice})>{};
        for (final m in i.selectedModifiers) {
          final prev = counts[m.name];
          counts[m.name] = (
            qty: (prev?.qty ?? 0) + 1,
            totalPrice: (prev?.totalPrice ?? 0.0) + m.price,
          );
        }
        var k = 0;
        counts.forEach((name, info) {
          mods.add(
            ReceiptSubItem(
              id: k++,
              name: info.qty > 1 ? '$name (x${info.qty})' : name,
              price: info.totalPrice,
              quantity: info.qty,
            ),
          );
        });
      }

      final itemTaxBreakdowns = _pricing.itemTaxBreakdowns;
      final itemTb = idx < itemTaxBreakdowns.length ? itemTaxBreakdowns[idx] : null;
      final bool hasProdTax = itemTb != null &&
          itemTb.source == 'product_wise' &&
          itemTb.productTaxEnabled &&
          itemTb.totalTaxAmount > 0;

      out.add(
        ReceiptItem(
          cartItemId: idx,
          productId: i.product.id,
          categoryId: i.product.categoryId,
          labelPrinterEnabled: i.product.labelPrinterEnabled,
          name: i.product.name,
          quantity: i.quantity,
          lineTotal: i.total,
          comboItems: combos,
          selectedModifiers: mods,
          notes: normalizeItemNote(i.notes),
          productTaxAmount: hasProdTax ? itemTb.totalTaxAmount : 0.0,
          hasProductBasedTax: hasProdTax,
        ),
      );
    }
    return out;
  }

  List<Map<String, dynamic>> _buildItemsPayload() {
    return _cart.map((i) {
      final varLabel = i.selectedVariation?.displayLabel.trim() ?? '';
      final title =
          varLabel.isNotEmpty ? '${i.product.name} ($varLabel)' : i.product.name;
      String formattedName;
      if (i.modifierEntries.isNotEmpty || i.comboSelections.isNotEmpty) {
        formattedName = formatOrderItemDisplayName(
          product: i.product,
          variationLabel: varLabel.isEmpty ? null : varLabel,
          modifierEntries: i.modifierEntries,
          comboSelections: i.comboSelections,
          formatPrice: formatCurrency,
        );
      } else {
        formattedName = title;
        if (i.product.isCombo && i.product.comboItems.isNotEmpty) {
          final comboSubItems = i.product.comboItems
              .map((c) => '> ${c.name}')
              .join('\n');
          formattedName += '\n$comboSubItems';
        } else if (i.selectedModifiers.isNotEmpty) {
          Map<String, int> modCounts = {};
          for (var m in i.selectedModifiers) {
            modCounts[m.name] = (modCounts[m.name] ?? 0) + 1;
          }
          final modSubItems = modCounts.entries
              .map((e) => e.value > 1 ? '• ${e.key} (x${e.value})' : '• ${e.key}')
              .join('\n');
          formattedName += '\n$modSubItems';
        }
      }

      final modifiersPayload = buildOrderItemModifiersPayload(
        isCombo: i.product.isCombo,
        modifierEntries: i.modifierEntries,
        selectedModifiers: i.selectedModifiers,
        originalLegacyModifiers:
            i.isPriceOverridden ? i.originalLegacyModifiers : null,
      );

      final effectiveBasePrice = i.isPriceOverridden
          ? (i.adjustedBasePrice ??
              ((i.unitPrice - i.modifiersPerUnit) > 0
                  ? roundMoney2(i.unitPrice - i.modifiersPerUnit)
                  : 0.0))
          : i.basePrice;

      return {
        'product_id': i.product.id,
        if (i.selectedVariation != null) ...{
          'variation_id': i.selectedVariation!.id,
          'variation_sku': i.selectedVariation!.sku,
          if (i.selectedVariation!.barcode != null)
            'variation_barcode': i.selectedVariation!.barcode,
          'variation_label': i.selectedVariation!.displayLabel,
          'variation_options_json':
              i.selectedVariation!.options.map((o) => o.toJson()).toList(),
        },
        'product_name': formattedName,
        'product_type': i.product.productType,
        'base_price': effectiveBasePrice,
        'modifiers_total': roundMoney2(i.modifiersPerUnit),
        'quantity': i.quantity,
        'price': roundMoney2(i.unitPrice),
        if (i.isPriceOverridden) ...{
          'is_price_overridden': true,
          'original_base_price': i.effectiveOriginalBasePrice,
        },
        if (modifiersPayload != null) 'modifiers': modifiersPayload,
        if (i.product.isCombo && i.comboSelections.isNotEmpty)
          'combo_selections':
              i.comboSelections.map((c) => c.toOrderJson()).toList(),
        if (normalizeItemNote(i.notes) != null)
          'notes': normalizeItemNote(i.notes),
      };
    }).toList();
  }

  void _clearCartState() {
    setState(() {
      _cart.clear();
      _discountType = 'none';
      _discountValue = 0.0;
      _appliedCoupons = [];
      _customerId = null;
      _customerName = null;
      _customerPhone = null;
      _customerCredits = null;
      _customerPoints = null;
      _currentOrderNumber = null;
    });
  }

  Future<void> _handlePlaceOrder() async {
    if (_isPlacingOrder || _cart.isEmpty) return;
    _isPlacingOrder = true;
    try {
      await _performPlaceOrder();
    } finally {
      _isPlacingOrder = false;
    }
  }

  Future<void> _performPlaceOrder() async {
    if (!_revalidateAppliedCoupon()) return;

    // Call GET /api/products/sync-status before Place Order
    final syncResult = await checkProductSyncBeforeProceeding(
      context,
      actionTitle: 'Place Order',
    );
    if (syncResult == ProductSyncGateResult.synced ||
        syncResult == ProductSyncGateResult.cancelled ||
        !mounted) {
      return;
    }

    final modErr = _findCartModifierError();
    if (modErr != null) {
      _showSnackBar(modErr, isError: true);
      return;
    }

    // Validate stock for Track-Stock-enabled items (skips API if all items are untracked)
    final stockOk = await validateCartStocksBeforeOrder(
      context,
      _cart.map(
        (c) => (
          product: c.product,
          variation: c.selectedVariation,
          quantity: c.quantity,
        ),
      ),
    );
    if (!stockOk || !mounted) return;

    // 5. Quick Sale – Place Order Popup
    // Immediately display the existing Place Order popup with its exact height and width.
    // Initially, show only a loader inside the popup while the API request is processing.
    // Once the response is received, display the available options: Pending Order, Complete Order
    final mode = await showQuickSalePlaceOrderDialog(
      context: context,
      grandTotal: _grandTotal,
      onPreCheck: () async {
        final syncStatus = await ProductService.instance.checkSyncStatus();
        if (syncStatus.syncRequired) {
          throw ProductSyncRequiredException(
            message: syncStatus.message?.isNotEmpty == true
                ? syncStatus.message!
                : 'Some products have been updated in the Admin Panel. Please update product before placing order.',
            pendingProductIds: syncStatus.pendingProductIds,
            pendingModifierIds: syncStatus.pendingModifierIds,
            pendingModifierSetIds: syncStatus.pendingModifierSetIds,
            pendingCount: syncStatus.pendingCount,
          );
        }
      },
    );
    if (mode == null || !mounted) return;

    // 5.1 Quick Sale – Pending Order
    // When the user clicks Pending Order:
    // Immediately display the existing Order Saved as Pending popup.
    // Maintain its exact existing dimensions.
    // Show only a loader while the pending order API request is processing.
    // Once the response is received, display the pending order confirmation details.
    if (mode == 'pending') {
      if (!await RegisterClosedDialog.checkOfflineRegisterFromSqlite(context)) {
        return;
      }
      if (!mounted) return;
      final rejectedRes = await showQuickSalePendingOrderDialog(
        context: context,
        initialGrandTotal: _grandTotal,
        onSavePending: () async {
          final itemsPayload = _buildItemsPayload();
          final res = await OrderService.instance.placeOrder(
            items: itemsPayload,
            subtotal: _subtotal,
            discountType: _discountType,
            discountValue: _discountValue,
            discountAmount: _discountAmount,
            taxPercentage: _pricing.taxPercentage,
            taxAmount: _taxAmount,
            taxGroupId: _pricing.taxGroupId,
            taxGroupName: _pricing.taxGroupName,
            taxBreakdown: _pricing.taxBreakdown,
            itemTaxBreakdowns: _pricing.itemTaxBreakdowns,
            productBasedTaxEnabled: _productBasedTaxEnabled,
            grandTotal: _grandTotal,
            orderStatus: OrderService.statusPending,
            orderType: OrderService.typeQuickSale,
            customerId: _customerId,
            customerName: _customerName,
            customerPhone: _customerPhone,
            couponId: _appliedCoupons.isNotEmpty && _appliedCoupons.first.id > 0
                ? _appliedCoupons.first.id
                : null,
            couponCode: _appliedCoupons.isNotEmpty
                ? _appliedCoupons.first.couponCode
                : null,
            coupons: _appliedCoupons.isNotEmpty ? _appliedCoupons : null,
          );
          if (res['success'] != true && isOutOfStockErrorResult(res)) {
            return {
              ...res,
              'message': buildOutOfStockErrorMessage(res),
            };
          }
          return res;
        },
        onFinish: () {
          _clearCartState();
        },
      );
      if (rejectedRes != null && mounted) {
        setState(() => _appliedCoupons = []);
        await showCouponValidationPopup(
          context,
          title: rejectedRes['title']?.toString().isNotEmpty == true
              ? rejectedRes['title'].toString()
              : 'Unable to Apply Coupon',
          message: rejectedRes['message']?.toString().isNotEmpty == true
              ? rejectedRes['message'].toString()
              : 'The applied coupon could not be redeemed. Please review your order.',
        );
      }
      return;
    }

    if (!await RegisterClosedDialog.checkOfflineRegisterFromSqlite(context)) {
      return;
    }
    if (!mounted) return;

    // 5.2 Quick Sale – Complete Order and Payment Selection
    // When the user clicks Complete Order:
    // Immediately display the existing Select Payment Type popup.
    // Maintain the exact existing height and width.
    // Show only a loader while the required API data is loading.
    // Once the response is received, display the payment methods and required details.
    final chosen = await showPaymentMethodSelectionDialog(
      context,
      subtitle: 'Quick Sale · Complete Order',
      grandTotal: _grandTotal,
      customerId: _customerId,
      customerName: _customerName,
      customerCredits: _customerCredits,
      customerPoints: _customerPoints,
      preLoadCheck: () async {
        final syncStatus = await ProductService.instance.checkSyncStatus();
        if (syncStatus.syncRequired) {
          throw ProductSyncRequiredException(
            message: syncStatus.message?.isNotEmpty == true
                ? syncStatus.message!
                : 'Some products have been updated in the Admin Panel. Please update product before proceeding with payment.',
            pendingProductIds: syncStatus.pendingProductIds,
            pendingModifierIds: syncStatus.pendingModifierIds,
            pendingModifierSetIds: syncStatus.pendingModifierSetIds,
            pendingCount: syncStatus.pendingCount,
          );
        }
      },
    );
    if (chosen == null || !mounted) return;
    final selectedPaymentMethod = chosen.paymentMethod;
    final splitPayments = chosen.splitPayments;

    // Subterminal cash gating check before initiating transaction
    if (!RegisterClosedDialog.checkCanTransact(
      context: context,
      paymentMethod: selectedPaymentMethod,
    )) {
      return;
    }

    // 5.3 Quick Sale – Receipt Popup
    // After selecting the payment method and clicking Complete:
    // Immediately display the existing Receipt popup.
    // Initially, show only a loader inside the popup.
    // Once the receipt API response is received, display the receipt details.
    // If the API fails, display an appropriate error message.
    // Preserve existing receipt printing functionality.
    String? completedOrderNumber;
    double? completedGrandTotal;

    final receiptDone = await showReceiptPreview(
      context: context,
      forceShowPreview: true,
      loadReceipt: () async {
        final itemsPayload = _buildItemsPayload();
        final res = await OrderService.instance.placeOrder(
          items: itemsPayload,
          subtotal: _subtotal,
          discountType: _discountType,
          discountValue: _discountValue,
          discountAmount: _discountAmount,
          taxPercentage: _pricing.taxPercentage,
          taxAmount: _taxAmount,
          taxGroupId: _pricing.taxGroupId,
          taxGroupName: _pricing.taxGroupName,
          taxBreakdown: _pricing.taxBreakdown,
          itemTaxBreakdowns: _pricing.itemTaxBreakdowns,
          productBasedTaxEnabled: _productBasedTaxEnabled,
          grandTotal: _grandTotal,
          orderStatus: OrderService.statusCompleted,
          orderType: OrderService.typeQuickSale,
          customerId: _customerId,
          customerName: _customerName,
          customerPhone: _customerPhone,
          paymentMethod: selectedPaymentMethod,
          splitPayments: splitPayments,
          couponId: _appliedCoupons.isNotEmpty && _appliedCoupons.first.id > 0
              ? _appliedCoupons.first.id
              : null,
          couponCode: _appliedCoupons.isNotEmpty
              ? _appliedCoupons.first.couponCode
              : null,
          coupons: _appliedCoupons.isNotEmpty ? _appliedCoupons : null,
        );

        if (res['success'] != true) {
          final syncEx = ProductSyncRequiredException.tryFromResponseMap(res);
          if (syncEx != null) throw syncEx;
          if (isOutOfStockErrorResult(res)) {
            throw Exception(buildOutOfStockErrorMessage(res));
          }
          throw Exception(
            res['message'] ?? ApiErrorHelper.standardErrorMessage,
          );
        }

        final orderNum = res['order_number'] as String? ?? 'ORD-0000';
        final paidTotal = res['grand_total'] != null
            ? AppConstants.parseDouble(res['grand_total'])
            : _grandTotal;
        final serverTaxAmt = res['tax_amount'] != null
            ? AppConstants.parseDouble(res['tax_amount'])
            : _taxAmount;
        final serverDiscountAmt = res['discount_amount'] != null
            ? AppConstants.parseDouble(res['discount_amount'])
            : _discountAmount;
        final serverCoupons = ReceiptCouponEntry.listFromOrderMap(res);
        final receiptCoupons = serverCoupons.isNotEmpty
            ? serverCoupons
            : [
                for (final c in _pricing.appliedCoupons)
                  ReceiptCouponEntry(
                    couponId: c.coupon.id > 0 ? c.coupon.id : null,
                    couponName: c.coupon.couponName,
                    couponCode: c.coupon.couponCode,
                    couponType: c.coupon.couponType,
                    deductionMode: c.deductionMode,
                    quantity: c.quantity,
                    unitDiscountAmount: c.unitDiscountAmount,
                    actualDiscountAmount: c.totalDiscountAmount,
                  ),
              ];
        final couponDetails = res['coupon_details'] is Map
            ? Map<String, dynamic>.from(res['coupon_details'] as Map)
            : null;
        final primaryCoupon = _appliedCoupons.isNotEmpty ? _appliedCoupons.first.coupon : null;
        final couponName = receiptCoupons.isNotEmpty
            ? receiptCoupons.map((c) => c.couponName).join(', ')
            : (couponDetails?['coupon_name']?.toString() ?? primaryCoupon?.couponName);
        final couponCode = couponDetails?['coupon_code']?.toString() ??
            res['applied_coupon_code']?.toString() ??
            primaryCoupon?.couponCode;
        final couponType =
            couponDetails?['coupon_type']?.toString() ?? primaryCoupon?.couponType;
        final couponDiscount = res['coupon_discount_amount'] != null
            ? AppConstants.parseDouble(res['coupon_discount_amount'])
            : (couponDetails?['actual_discount_amount'] != null
                ? AppConstants.parseDouble(couponDetails!['actual_discount_amount'])
                : _couponDiscountAmount);
        final couponMode = res['coupon_deduction_mode']?.toString() ??
            couponDetails?['deduction_mode']?.toString() ??
            ((couponName != null || couponCode != null || couponDiscount > 0)
                ? _pricing.deductionMode
                : null);
        final couponBeforeOverride = res['coupon_before_gst_amount'] != null
            ? AppConstants.parseDouble(res['coupon_before_gst_amount'])
            : _pricing.beforeGstCouponDiscount;
        final couponAfterOverride = res['coupon_after_gst_amount'] != null
            ? AppConstants.parseDouble(res['coupon_after_gst_amount'])
            : _pricing.afterGstCouponDiscount;
        final couponAppliedAt = couponDetails?['applied_at']?.toString();

        final pricingRo = _pricing.roundOffAmount;
        final serverRo = res['round_off_amount'] != null
            ? AppConstants.parseDouble(res['round_off_amount'])
            : null;
        final finalRo = serverRo ?? (_pricing.hasRoundOff ? pricingRo : 0.0);

        final serverOrigAmt = res['original_amount'] != null
            ? AppConstants.parseDouble(res['original_amount'])
            : null;
        final finalOrigAmt = (serverOrigAmt != null && serverOrigAmt > 0)
            ? serverOrigAmt
            : (_pricing.hasRoundOff ? _pricing.originalAmount : null);

        final serverPayableAmt = res['payable_amount'] != null
            ? AppConstants.parseDouble(res['payable_amount'])
            : null;
        final finalPayableAmt = (serverPayableAmt != null && serverPayableAmt > 0)
            ? serverPayableAmt
            : (_pricing.hasRoundOff ? _pricing.payableAmount : paidTotal);

        final serverRoType = res['round_off_type']?.toString();
        final finalRoType = serverRoType ?? (_pricing.hasRoundOff ? _roundOffType : null);

        final completedId = AppConstants.parseInt(res['order_id'] ?? res['id']);
        Map<String, dynamic>? kitchenSnapshot;
        if (completedId != 0) {
          ReceiptAutoPrint.instance.markAsPrinted(completedId);
          final fullOrderMap = Map<String, dynamic>.from(
            res['order'] is Map ? res['order'] as Map : {},
          );
          fullOrderMap['id'] = completedId;
          fullOrderMap['order_number'] = orderNum;
          if (!fullOrderMap.containsKey('items') ||
              (fullOrderMap['items'] is List &&
                  (fullOrderMap['items'] as List).isEmpty)) {
            fullOrderMap['items'] = [
              for (final item in itemsPayload) Map<String, dynamic>.from(item),
            ];
          }
          kitchenSnapshot = fullOrderMap;
        }

        // Display preview immediately with cached business name while all
        // remaining metadata, kitchen claim/detail fetch/print, and customer
        // thermal printing execute independently in the background.
        final cachedBusinessName =
            PostPaymentReceiptCoordinator.resolveCachedBusinessName();

        completedOrderNumber = orderNum;
        completedGrandTotal = paidTotal;

        final serverBreakdown = OrderTaxBreakdownItem.parseList(
          res['order'] is Map ? (res['order'] as Map)['tax_breakdown'] : null,
        );
        final effectiveBreakdown = serverBreakdown.isNotEmpty
            ? serverBreakdown
            : _pricing.taxBreakdown;
        final serverTaxPct = res['order'] is Map &&
                (res['order'] as Map)['tax_percentage'] != null
            ? (double.tryParse('${(res['order'] as Map)['tax_percentage']}') ??
                _pricing.taxPercentage)
            : _pricing.taxPercentage;
        final serverPointsEarned = res['points_earned'] != null
            ? AppConstants.parseInt(res['points_earned'])
            : (res['order'] is Map && (res['order'] as Map)['points_earned'] != null
                ? AppConstants.parseInt((res['order'] as Map)['points_earned'])
                : 0);
        final serverPointsRedeemed = res['points_redeemed'] != null
            ? AppConstants.parseInt(res['points_redeemed'])
            : (res['order'] is Map && (res['order'] as Map)['points_redeemed'] != null
                ? AppConstants.parseInt((res['order'] as Map)['points_redeemed'])
                : 0);
        final receiptOrder = ReceiptOrder(
          orderNumber: orderNum,
          status: OrderService.statusCompleted,
          subtotal: _subtotal,
          discount: serverDiscountAmt,
          taxAmount: serverTaxAmt,
          taxPercentage: serverTaxPct,
          taxBreakdown: effectiveBreakdown,
          total: paidTotal,
          originalAmount: finalOrigAmt,
          roundOffAmount: finalRo,
          payableAmount: finalPayableAmt,
          roundOffType: finalRoType,
          createdAt: DateTime.now(),
          orderType: OrderService.typeQuickSale,
          customerName: _customerName,
          customerPhone: _customerPhone,
          paymentMethod: selectedPaymentMethod,
          splitPayments: splitPayments,
          pointsEarned: serverPointsEarned,
          pointsRedeemed: serverPointsRedeemed,
          couponName: couponName,
          couponCode: couponCode,
          couponType: couponType,
          couponDiscount: couponDiscount,
          couponDeductionMode: couponMode,
          couponAppliedAt: couponAppliedAt,
          coupons: receiptCoupons,
          couponBeforeGstDiscountOverride: couponBeforeOverride,
          couponAfterGstDiscountOverride: couponAfterOverride,
        );
        final receiptItems = _buildReceiptItems();

        final postPaymentJob =
            PostPaymentReceiptCoordinator.instance.startQuickSalePostPayment(
          order: receiptOrder,
          items: receiptItems,
          kitchenOrderSnapshot: kitchenSnapshot ?? const <String, dynamic>{},
          shouldPrintKitchen: kitchenSnapshot != null,
          initialBusinessName: cachedBusinessName,
        );

        return ReceiptLoadPayload(
          order: receiptOrder,
          items: receiptItems,
          businessName: cachedBusinessName,
          externalJob: postPaymentJob,
        );
      },
    );

    if (receiptDone != true || !mounted) return;

    // 5.4 Quick Sale – Order Completed Popup
    // When the user clicks Done in the Receipt popup:
    // Immediately display the existing Order Completed popup.
    // Show only a loader while the order completion API is processing.
    // Once the response is received, display the order completion details.
    // Handle API failures with an appropriate error message.
    await showOrderCompletedDialog(
      context: context,
      orderNum: completedOrderNumber ?? 'ORD-0000',
      orderType: 'Quick Sale',
      selectedPaymentMethod: selectedPaymentMethod,
      initialPaidTotal: completedGrandTotal ?? _grandTotal,
      onCompleteOrder: () async {
        return {
          'success': true,
          'order_number': completedOrderNumber,
          'grand_total': completedGrandTotal ?? _grandTotal,
        };
      },
      onFinish: () {
        _clearCartState();
      },
    );
  }
}

// ══════════════════════════════════════════════════════
//  DASHED DIVIDER WIDGET
// ══════════════════════════════════════════════════════

class _DashedDivider extends StatelessWidget {
  const _DashedDivider();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final boxWidth = constraints.constrainWidth();
        const dashWidth = 5.0;
        const dashHeight = 1.0;
        final dashCount = (boxWidth / (2 * dashWidth)).floor();
        return Flex(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          direction: Axis.horizontal,
          children: List.generate(dashCount, (_) {
            return const SizedBox(
              width: dashWidth,
              height: dashHeight,
              child: DecoratedBox(
                decoration: BoxDecoration(color: Color(0xFFE5E7EB)),
              ),
            );
          }),
        );
      },
    );
  }
}
