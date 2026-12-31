import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../services/business_module_service.dart';
import '../models/category_model.dart';
import '../models/coupon_model.dart';
import '../models/floor_table_model.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../models/stock_record_model.dart';
import '../models/tax_model.dart';
import '../services/barcode_cart_mixin.dart';
import '../services/floor_table_service.dart';
import '../state/floor_plan_state.dart';
import '../state/product_catalog.dart';
import '../state/stock_store.dart';
import '../widgets/stock_validation_helper.dart';
import '../widgets/apply_coupon_dialog.dart';
import '../widgets/category_selector.dart';
import '../widgets/out_of_stock_overlay.dart';
import '../widgets/product_image.dart';
import '../widgets/product_search_bar.dart';
import '../widgets/variation_selection_dialog.dart';
import '../data/order_sqlite.dart';
import '../services/app_mode_controller.dart';
import '../services/offline_sync_service.dart';
import '../services/order_service.dart';
import '../services/post_payment_receipt_coordinator.dart';
import '../services/product_service.dart';
import '../services/settings_service.dart';
import '../services/receipt_auto_print.dart';
import '../services/receipt_service.dart';
import '../services/socket_service.dart';
import '../services/terminal_service.dart';
import '../utils/api_error_helper.dart';
import '../utils/cart_signature.dart';
import '../utils/kitchen_delta.dart';
import '../utils/order_pricing.dart';
import '../utils/proportional_price.dart';
import '../widgets/api_error_dialog.dart';
import '../widgets/api_error_toaster.dart';
import '../utils/order_void_helper.dart';

import '../widgets/cart_item_note_dialog.dart';
import '../widgets/cart_quantity_dialog.dart';
import '../widgets/discount_dialog.dart';
import '../widgets/payment_method_dialog.dart';
import '../widgets/receipt_preview_dialog.dart';
import '../widgets/cash_float/register_closed_dialog.dart';
import '../widgets/customer_order_section.dart';
import '../widgets/kitchen_in_dialog.dart';
import '../widgets/order_completed_dialog.dart';
import '../widgets/smart_order_qr_dialog.dart';
import '../widgets/tax_breakdown_dialog.dart';

import '../models/modifier_model.dart';
import '../models/product_modifier_model.dart';
import '../models/receipt_model.dart';
import '../widgets/modifier_selection_dialogs.dart';
import '../widgets/table_pax_selection_dialog.dart';

// ══════════════════════════════════════════════════════
//  CART ITEM MODEL
// ══════════════════════════════════════════════════════

class _DineInCartItem {
  final ProductModel product;
  final ProductVariationModel? selectedVariation;
  int quantity;
  double customPrice;
  bool isPriceOverridden;
  List<ProductModifierModel> selectedModifiers;
  List<SelectedModifierEntry> modifierEntries;
  List<SelectedComboItemConfig> comboSelections;
  final bool isHistoricalSnapshot;
  String? historicalFormattedName;
  final double? explicitBasePrice;
  double? originalBasePrice;
  double? adjustedBasePrice;
  List<SelectedModifierEntry>? originalModifierEntries;
  List<SelectedComboItemConfig>? originalComboSelections;
  List<ProductModifierModel>? originalLegacyModifiers;
  final ItemTaxBreakdown? historicalTaxSnapshot;
  String? notes;

  _DineInCartItem({
    required this.product,
    this.selectedVariation,
    int quantity = 1,
    double? customPrice,
    this.isPriceOverridden = false,
    List<ProductModifierModel>? selectedModifiers,
    List<SelectedModifierEntry>? modifierEntries,
    List<SelectedComboItemConfig>? comboSelections,
    this.isHistoricalSnapshot = false,
    this.historicalFormattedName,
    this.explicitBasePrice,
    this.originalBasePrice,
    this.adjustedBasePrice,
    this.originalModifierEntries,
    this.originalComboSelections,
    this.originalLegacyModifiers,
    this.historicalTaxSnapshot,
    this.notes,
  }) : quantity = quantity,
       selectedModifiers =
           selectedModifiers ??
           ((modifierEntries == null && product.isModifier)
               ? List.from(product.modifiers)
               : []),
       modifierEntries = List<SelectedModifierEntry>.from(modifierEntries ?? const []),
       comboSelections = List<SelectedComboItemConfig>.from(comboSelections ?? const []),
       customPrice =
           customPrice ??
           ((selectedVariation?.price ?? product.price) +
               ((modifierEntries != null && modifierEntries.isNotEmpty)
                   ? modifierEntries.fold(
                       0.0,
                       (s, m) => s + m.totalPerParentUnit,
                     )
                   : (comboSelections != null && comboSelections.isNotEmpty)
                       ? comboSelections.fold(
                           0.0,
                           (s, c) => s + c.modifiersTotal,
                         )
                       : (selectedModifiers ??
                               (product.isModifier ? product.modifiers : []))
                           .fold(0.0, (s, m) => s + m.price)));

  double get unitPrice => customPrice;
  double get total => roundMoney2(unitPrice * quantity);
  double get basePrice =>
      explicitBasePrice ?? selectedVariation?.price ?? product.price;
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

  /// Inputs representing the immutable original modifiers for proportional
  /// price scaling and live preview inside the Update Price dialog.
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
    // Clear stale historical label so formattedName shows updated modifier prices.
    if (modifierEntries.isNotEmpty || comboSelections.isNotEmpty || selectedModifiers.isNotEmpty) {
      historicalFormattedName = null;
    }
  }

  String get signature {
    final baseSig = cartSignatureV2(
      product: product,
      unitPrice: unitPrice,
      variationId: selectedVariation?.id,
      legacyModifiers: selectedModifiers,
      modifierEntries: modifierEntries,
      comboSelections: comboSelections,
      notes: notes,
    );
    if (isHistoricalSnapshot && historicalFormattedName != null) {
      return '$baseSig|H:$historicalFormattedName';
    }
    return baseSig;
  }

  /// The line's name exactly as the backend stores it and the kitchen prints it.
  String get formattedName {
    if (historicalFormattedName != null &&
        historicalFormattedName!.isNotEmpty) {
      return historicalFormattedName!;
    }

    final varLabel = selectedVariation?.displayLabel.trim() ?? '';
    final title =
        varLabel.isNotEmpty ? '${product.name} ($varLabel)' : product.name;

    if (modifierEntries.isNotEmpty || comboSelections.isNotEmpty) {
      return formatOrderItemDisplayName(
        product: product,
        variationLabel: varLabel.isEmpty ? null : varLabel,
        modifierEntries: modifierEntries,
        comboSelections: comboSelections,
        formatPrice: formatCurrency,
      );
    }

    if (product.isCombo && product.comboItems.isNotEmpty) {
      return '$title\n'
          '${product.comboItems.map((c) => '> ${c.name}').join('\n')}';
    }

    if (selectedModifiers.isNotEmpty) {
      final counts = <String, int>{};
      for (final m in selectedModifiers) {
        counts[m.name] = (counts[m.name] ?? 0) + 1;
      }
      return '$title\n'
          '${counts.entries.map((e) => e.value > 1 ? '• ${e.key} (x${e.value})' : '• ${e.key}').join('\n')}';
    }

    return title;
  }

  /// Shape the orders API expects for this line.
  Map<String, dynamic> toOrderItem() {
    final modifiersPayload = buildOrderItemModifiersPayload(
      isCombo: product.isCombo,
      modifierEntries: modifierEntries,
      selectedModifiers: selectedModifiers,
      originalLegacyModifiers:
          isPriceOverridden ? originalLegacyModifiers : null,
    );

    final effectiveBasePrice = isPriceOverridden
        ? (adjustedBasePrice ??
            ((unitPrice - modifiersPerUnit) > 0
                ? roundMoney2(unitPrice - modifiersPerUnit)
                : 0.0))
        : basePrice;

    return {
      'product_id': product.id,
      if (selectedVariation != null) ...{
        'variation_id': selectedVariation!.id,
        'variation_sku': selectedVariation!.sku,
        if (selectedVariation!.barcode != null)
          'variation_barcode': selectedVariation!.barcode,
        'variation_label': selectedVariation!.displayLabel,
        'variation_options_json':
            selectedVariation!.options.map((o) => o.toJson()).toList(),
      },
      'product_name': formattedName,
      'product_type': product.productType,
      'base_price': effectiveBasePrice,
      'modifiers_total': roundMoney2(modifiersPerUnit),
      'quantity': quantity,
      'price': roundMoney2(unitPrice),
      if (isPriceOverridden) ...{
        'is_price_overridden': true,
        'original_base_price': effectiveOriginalBasePrice,
      },
      if (isHistoricalSnapshot && !isPriceOverridden) 'preserve_snapshot': true,
      if (historicalTaxSnapshot != null)
        'tax_breakdown': historicalTaxSnapshot!.toJson(),
      if (modifiersPayload != null) 'modifiers': modifiersPayload,
      if (product.isCombo && comboSelections.isNotEmpty)
        'combo_selections': comboSelections.map((c) => c.toOrderJson()).toList(),
      if (normalizeItemNote(notes) != null) 'notes': normalizeItemNote(notes),
    };
  }

  /// Identity the kitchen tracks this line by — see [kitchenItemKey].
  String get kitchenKey => kitchenItemKey(
        product.id,
        formattedName,
        unitPrice,
        notes: normalizeItemNote(notes),
      );
}

// ══════════════════════════════════════════════════════
//  PER-TABLE CART STATE
// ══════════════════════════════════════════════════════

class _DineInVoidItem {
  final int? productId;
  final String productName;
  final double price;
  int quantity;
  final List<String> modifierNames;
  final List<String> comboItemNames;

  _DineInVoidItem({
    this.productId,
    required this.productName,
    required this.price,
    required this.quantity,
    this.modifierNames = const [],
    this.comboItemNames = const [],
  });

  Map<String, dynamic> toJson() => {
        'product_id': productId,
        'product_name': productName,
        'price': price,
        'quantity': quantity,
        'modifier_names': modifierNames,
        'combo_item_names': comboItemNames,
      };

  factory _DineInVoidItem.fromJson(Map<String, dynamic> json) {
    return _DineInVoidItem(
      productId: json['product_id'] != null
          ? AppConstants.parseInt(json['product_id'])
          : null,
      productName: json['product_name'] as String? ?? 'Product',
      price: AppConstants.parseDouble(json['price']),
      quantity: AppConstants.parseInt(json['quantity'], 1),
      modifierNames: (json['modifier_names'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      comboItemNames: (json['combo_item_names'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
    );
  }
}

class _TableCartState {
  List<_DineInCartItem> items = [];
  final List<_DineInVoidItem> voidedItems = [];
  String discountType = 'none';
  double discountValue = 0.0;
  List<AppliedCouponEntry> appliedCoupons = [];
  bool serverHadCoupon = false;
  double get subtotal => items.fold(0.0, (s, i) => s + i.total);
  int get totalQuantity => items.fold(0, (s, i) => s + i.quantity);
  int?
  activeOrderId; // Existing KitchenIn order id for this table (null if new)
  String?
  activeOrderNumber; // Order number of that order — printed on the receipt
  String? orderSource;
  String? paymentMethod;
  String? businessId;
  int? customerId;
  String? customerName;
  String? customerPhone;
  double? customerCredits;
  int? customerPoints;
  int? pax;

  bool get isMovedToKitchenIn => activeOrderId != null && activeOrderId! > 0;

  bool get isStaticQrPayAtCounter {
    final src = (orderSource ?? '').trim().toLowerCase();
    final pm = (paymentMethod ?? '').trim().toLowerCase();
    return src == 'smart ordering' &&
        (pm == 'pay at counter' || pm == 'pay_at_counter');
  }

  /// Whether this cart holds changes the server has not seen.
  ///
  /// Set by every edit made on this screen and cleared when the cart is loaded
  /// from an order. It is what lets a live update from a handheld refresh an
  /// open table without discarding a line the cashier is part-way through
  /// ringing — "is the cart empty" cannot tell those apart, because a cart
  /// loaded from an existing order is not empty either.
  bool hasLocalEdits = false;
  bool hasPriceEdits = false;
  int? expectedOrderId;
  int expectedRevisionNumber = 0;
  Map<String, dynamic>? remoteConflictOrder;
  String? remoteConflictMessage;

  /// What the kitchen has already been told about, keyed by
  /// [_DineInCartItem.kitchenKey].
  ///
  /// Loaded from the server alongside the order rather than remembered here:
  /// the kitchen's memory has to outlive this screen and this device. A waiter
  /// can send a round from a handheld, and the cashier reopening the table must
  /// not be offered the chance to reprint it.
  ///
  /// Advanced only after a print reports success, which is what makes a failed
  /// Kitchen In cost an attempt rather than a round of food.
  Map<String, int> kitchenSent = {};

  /// Tracked scope quantities (`'<productId>:<variationId ?? 0>'`) already
  /// committed on [activeOrderId], used to compute incremental validation
  /// deltas and remaining table stock capacity.
  Map<String, int> committedScopeQty = {};

  /// The cart collapsed the way the kitchen counts it — one entry per distinct
  /// dish-and-extras, quantities summed.
  Map<String, int> get kitchenCurrent {
    final out = <String, int>{};
    for (final item in items) {
      out[item.kitchenKey] = (out[item.kitchenKey] ?? 0) + item.quantity;
    }
    return out;
  }

  /// Whether Kitchen In has anything to send.
  ///
  /// The button's colour and whether a press does anything both come from here,
  /// so the two can never disagree. Note that it is a comparison of two states
  /// and not a "has been edited" flag: adding a dish and removing it again
  /// leaves nothing to print, and the button correctly goes back to grey.
  bool get hasPendingKitchenWork =>
      hasPendingKitchenChanges(kitchenCurrent, kitchenSent);
}

// ══════════════════════════════════════════════════════
//  DINE-IN SCREEN
// ══════════════════════════════════════════════════════

class DineInScreen extends StatefulWidget {
  const DineInScreen({super.key});

  @override
  State<DineInScreen> createState() => _DineInScreenState();
}

class _DineInScreenState extends State<DineInScreen>
    with BarcodeScanCartMixin<DineInScreen> {
  bool _isLoading = true;

  // Floors & Tables — the table selection view picks a floor and shows that
  // floor's tables. Once a table is open, its own floor is used for the order
  // and the menu view offers no floor control at all.
  List<FloorModel> _floors = [];
  FloorModel? _selectedFloor;
  List<TableModel> _tables = [];
  bool _isFloorPlanView = false;
  final ScrollController _floorPlanScrollCtrl = ScrollController();

  // Currently open cart table (null = showing table grid)
  TableModel? _cartTable;

  // Temporary cart state representing only the currently opened table's order.
  // Never retained across table switches or used as an independent source of truth.
  _TableCartState _cartState = _TableCartState();

  // Monotonic sequence & active fetch id to prevent rapid table taps or stale
  // async responses from loading the wrong table's order.
  int _openTableSeq = 0;
  int? _openingTableId;

  // Categories & Products — the shared catalogue, not this screen's own copy.
  //
  // Both this and Quick Sale used to fetch the menu in `initState`, so every
  // move between them re-downloaded it. Both now read the one catalogue and
  // neither of them calls the product API at all.
  final ProductCatalog _catalog = ProductCatalog.instance;

  String _selectedCategoryName = kAllCategories;
  final TextEditingController _searchCtrl = TextEditingController();
  String _searchQuery = '';

  List<CategoryModel> get _categories => _catalog.categories;

  // Global tax & active business/cart Tax Group from settings
  double _taxPercentage = 0.0;
  TaxGroupModel? _activeTaxGroup;
  bool _productBasedTaxEnabled = false;
  List<TaxItemModel> _availableTaxes = const [];
  List<TaxGroupModel> _availableTaxGroups = const [];

  // Round-Off from settings
  bool _roundOffEnabled = true;
  String _roundOffType = 'Round Up';
  double _roundOffValue = 0.05;

  // Configurable Grid Columns (3, 4, 5, 6, 7 per row)
  int _gridColumns = 4;
  bool _showProductImages = true;
  bool _showPrintQrInCart = true;
  int _qrOrderType = SettingsService.kQrOrderTypeDynamic;

  StreamSubscription<OrderEvent>? _orderSub;
  StreamSubscription<Map<String, dynamic>>? _tableSub;
  StreamSubscription<DateTime?>? _reconnectedSub;
  Timer? _servingScheduleTimer;
  int? _lastScheduleMinuteKey;
  int? _reloadTableInFlightId;
  TableModel? _reloadTableQueued;
  int? _kitchenInInFlightTableId;

  String _formatTableLabel(String tableName) {
    final trimmed = tableName.trim();
    if (trimmed.isEmpty) return 'Table';
    if (RegExp(r'^table\b', caseSensitive: false).hasMatch(trimmed)) {
      return trimmed;
    }
    return 'Table $trimmed';
  }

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
    // Cache-first, and a no-op once the catalogue is loaded. Arriving here from
    // Quick Sale issues no product request.
    _catalog.ensureLoaded();

    // Floor plan comes from the shared FloorPlanState singleton — loaded once
    // at login and kept in memory. This is a no-op after the first open.
    final floorState = FloorPlanState.instance;
    floorState.addListener(_onFloorPlanChanged);
    floorState.ensureLoaded();

    // Restore saved Dine-In table view preference (Grid vs Floor Plan)
    SettingsService.instance.getDineInTableView().then((view) {
      if (mounted) {
        final isFp = view == SettingsService.kDineInViewFloorPlan;
        if (_isFloorPlanView != isFp) {
          setState(() => _isFloorPlanView = isFp);
        }
      }
    });

    _fetchDineInData();

    // Live orders and table updates are forwarded into FloorPlanState
    // by SocketService automatically. The subscriptions below handle
    // this screen's own responsibilities (order reload for open cart).
    _orderSub = SocketService.instance.onOrderChanged.listen(_onLiveOrder);
    _tableSub = SocketService.instance.onTableUpdated.listen(_onLiveTableUpdated);
    _reconnectedSub = SocketService.instance.onReconnected.listen((_) {
      if (!mounted || AppModeController.instance.isOfflineMode) return;
      final open = _cartTable;
      if (open != null && !_cartState.hasLocalEdits) {
        _reloadOpenTableCart(open);
      }
    });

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

  @override
  void dispose() {
    _servingScheduleTimer?.cancel();
    _catalog.removeListener(_onCatalogChanged);
    StockStore.instance.removeListener(_onCatalogChanged);
    FloorPlanState.instance.removeListener(_onFloorPlanChanged);
    SettingsService.instance.syncRevision.removeListener(_onSettingsSynced);
    SettingsService.instance.activeTaxGroupNotifier.removeListener(_onActiveTaxGroupChanged);
    SettingsService.instance.productBasedTaxAllowedNotifier.removeListener(_onProductTaxSettingsChanged);
    SettingsService.instance.productBasedTaxEnabledNotifier.removeListener(_onProductTaxSettingsChanged);
    SettingsService.instance.taxesNotifier.removeListener(_onProductTaxSettingsChanged);
    SettingsService.instance.taxGroupsNotifier.removeListener(_onProductTaxSettingsChanged);
    stopBarcodeScanning();
    _orderSub?.cancel();
    _tableSub?.cancel();
    _reconnectedSub?.cancel();
    _searchCtrl.dispose();
    _floorPlanScrollCtrl.dispose();
    super.dispose();
  }

  void _onSettingsSynced() {
    _fetchDineInData();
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

  void _onCatalogChanged() {
    if (!mounted) return;
    _reconcileDineInCartWithCatalog();
    setState(() {});
  }

  void _reconcileDineInCartWithCatalog() {
    final allMods = _catalog.modifiers;
    final allSets = _catalog.modifierSets;
    final items = _cartState.items;
    for (var idx = 0; idx < items.length; idx++) {
      final item = items[idx];
      if (item.isHistoricalSnapshot) continue;
      if ((_cartState.kitchenSent[item.kitchenKey] ?? 0) > 0) continue;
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
        items[idx] = _DineInCartItem(
          product: res.product,
          selectedVariation: res.selectedVariation,
          quantity: item.quantity,
          customPrice: res.customPrice,
          isPriceOverridden: item.isPriceOverridden,
          selectedModifiers: item.selectedModifiers,
          modifierEntries: res.modifierEntries,
          comboSelections: res.comboSelections,
          explicitBasePrice: res.selectedVariation?.price ?? res.product.price,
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

  String? _findDineInCartModifierError() {
    for (final item in _cartState.items) {
      if (item.isHistoricalSnapshot) continue;
      final sentQty = _cartState.kitchenSent[item.kitchenKey] ?? 0;
      if (sentQty >= item.quantity) continue;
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

  /// Repaint the floor grid when FloorPlanState notifies a table change.
  ///
  /// FloorPlanState.notifyListeners() is called every time a table status is
  /// mutated — either locally (Kitchen In, Complete) or via a socket event
  /// from another terminal, or during a manual refresh. Listening here keeps
  /// this screen current with newly added or updated floors and tables.
  void _onFloorPlanChanged() {
    if (!mounted) return;
    final floorState = FloorPlanState.instance;
    final floors = floorState.floors;
    FloorModel? currentFloor = _selectedFloor;
    if (currentFloor != null) {
      final selectedId = currentFloor.id;
      final match = floors.where((f) => f.id == selectedId);
      currentFloor = match.isNotEmpty
          ? match.first
          : (floors.isNotEmpty ? floors.first : null);
    } else if (floors.isNotEmpty) {
      currentFloor = floors.first;
    }
    final updated = currentFloor != null
        ? floorState.tablesForFloor(currentFloor.id)
        : <TableModel>[];
    setState(() {
      _floors = floors;
      _selectedFloor = currentFloor;
      _tables = updated;
    });
  }

  /// Manually refreshes floors and tables from the backend.
  ///
  /// Fetches the latest floor/table data from the API, updates the local SQLite
  /// cache, and updates in-memory state. FloorPlanState.notifyListeners()
  /// then triggers _onFloorPlanChanged above to update the UI immediately.
  Future<void> _handleRefreshFloorPlan() async {
    final floorState = FloorPlanState.instance;
    if (floorState.isRefreshing) return;

    final ok = await floorState.refresh();
    if (!mounted) return;

    if (!ok) {
      if (!ApiErrorToaster.showIfStandardFailure(
        context,
        result: floorState.lastErrorResult,
      )) {
        ApiErrorToaster.show(context);
      }
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Floor plan and tables updated.',
          style: GoogleFonts.inter(color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        backgroundColor: AppConstants.posGreenDark,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ── BARCODE SCANNING ─────────────────────────────────────────
  //
  // Unlike Quick Sale, Dine-In has a step before the cart exists: a scan made
  // while the floor plan is showing has no table to go to.

  /// False on the table grid. Scanning there is answered with a message rather
  /// than dropped, because a silently ignored scan reads as broken hardware.
  @override
  bool get canAcceptScan => _cartTable != null;

  @override
  String get scanRejectedMessage =>
      'Open a table before scanning — a scanned item needs a cart to go into.';

  /// Routed through the same handler a tap on a product card uses, so a scanned
  /// dish with modifiers still opens the modifier popup, a combo still follows
  /// the combo flow, and a second scan of the same item raises the quantity on
  /// the existing line instead of adding a duplicate row.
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
  void showScanMessage(String message, {bool isError = false}) =>
      _showSnackBar(message, isError: isError);

  /// Repaint the floor plan when a dine-in order lands from another terminal.
  ///
  /// FloorPlanState already mutated the in-memory table status via SocketService.
  /// We only need to handle the open-cart reload here.
  void _onLiveOrder(OrderEvent event) {
    if (!mounted || AppModeController.instance.isOfflineMode) return;
    if (!event.isDineIn) return;

    final open = _cartTable;
    if (open != null && event.tableId == open.id) {
      // Ignore our own in-flight Kitchen In broadcast so a terminal never warns
      // itself that the table is occupied by itself.
      if (_kitchenInInFlightTableId == open.id) return;
      final myTermId = TerminalService.instance.current?.id;
      if (myTermId != null &&
          event.terminalId == myTermId &&
          _cartState.activeOrderId != null &&
          event.orderId == _cartState.activeOrderId) {
        return;
      }
      if (_cartState.hasLocalEdits) {
        unawaited(_captureRemoteTableConflict(open, event));
        return;
      }
      _reloadOpenTableCart(open);
    }
  }

  /// Fetches and persists the remote order into SQLite when another terminal
  /// modifies the open table while local unsaved edits exist, then surfaces a
  /// non-destructive sync notice in the cart panel when needed.
  Future<void> _captureRemoteTableConflict(
    TableModel table,
    OrderEvent event,
  ) async {
    try {
      final resolvedBizId =
          (table.businessId != null && table.businessId!.isNotEmpty)
              ? table.businessId!
              : (FloorPlanState.instance.currentBusinessId.isNotEmpty
                  ? FloorPlanState.instance.currentBusinessId
                  : null);
      final latestRes = await OrderService.instance.getActiveOrderForTableResult(
        table.id,
        businessId: resolvedBizId,
      );
      if (!mounted || _cartTable?.id != table.id) return;
      if (_kitchenInInFlightTableId == table.id) return;
      final latestOrder = latestRes['order'] is Map
          ? Map<String, dynamic>.from(latestRes['order'] as Map)
          : null;
      if (latestOrder == null) return;

      final myTermId = TerminalService.instance.current?.id;
      final lastTermId = latestOrder['last_terminal_id'] != null
          ? AppConstants.parseInt(latestOrder['last_terminal_id'])
          : null;
      if (myTermId != null && lastTermId != null && lastTermId == myTermId) {
        return;
      }

      final latestOrderId = AppConstants.parseInt(latestOrder['id']);
      final latestRev = AppConstants.parseInt(latestOrder['revision_number'], 1);
      final isSameSharedOrder = _cartState.activeOrderId != null &&
          _cartState.activeOrderId! > 0 &&
          latestOrderId == _cartState.activeOrderId;
      if (isSameSharedOrder && latestRev <= _cartState.expectedRevisionNumber) {
        return;
      }

      final orderNum = latestOrder['order_number']?.toString() ??
          (event.orderNumber.isNotEmpty
              ? event.orderNumber
              : '#${latestOrder['id'] ?? ''}');
      final terminalName = latestOrder['last_terminal_name']?.toString() ??
          latestOrder['terminal_name']?.toString() ??
          'another terminal';
      final tableLabel = _formatTableLabel(table.tableName);
      setState(() {
        _cartState.remoteConflictOrder = latestOrder;
        _cartState.remoteConflictMessage = isSameSharedOrder
            ? '$tableLabel order #$orderNum was updated by $terminalName. Refresh or add your items.'
            : '$tableLabel is occupied by $terminalName (Order #$orderNum).';
      });
    } catch (e) {
      debugPrint('_captureRemoteTableConflict warning: $e');
    }
  }

  Future<void> _appendLocalItemsToRemoteOrder(
    TableModel table,
    _TableCartState cartState,
  ) async {
    final itemsPayload = _currentCart.map((i) => i.toOrderItem()).toList();
    if (itemsPayload.isEmpty) {
      await _openTableCart(table, reopenIfClosed: true);
      return;
    }

    final res = await OrderService.instance.placeOrder(
      items: itemsPayload,
      subtotal: _subtotal,
      discountType: cartState.discountType,
      discountValue: cartState.discountValue,
      discountAmount: _discountAmount,
      taxPercentage: _pricing.taxPercentage,
      taxAmount: _taxAmount,
      taxGroupId: _pricing.taxGroupId,
      taxGroupName: _pricing.taxGroupName,
      taxBreakdown: _pricing.taxBreakdown,
      itemTaxBreakdowns: _pricing.itemTaxBreakdowns,
      productBasedTaxEnabled: _productBasedTaxEnabled,
      grandTotal: _grandTotal,
      orderStatus: OrderService.statusKitchenIn,
      orderType: OrderService.typeDineIn,
      floorId: table.floorId,
      floorName: table.floorName,
      tableId: table.id,
      tableName: table.tableName,
      pax: cartState.pax ?? 1,
      customerId: cartState.customerId,
      customerName: cartState.customerName,
      customerPhone: cartState.customerPhone,
      mergeMode: 'append',
    );
    if (!mounted) return;
    if (res['success'] == true) {
      final orderId = AppConstants.parseInt(res['order_id']);
      if (orderId != 0) {
        await FloorPlanState.instance.onTableOrderPlaced(
          tableId: table.id,
          orderId: orderId,
          orderNumber: res['order_number']?.toString() ?? '',
        );
      }
      await _openTableCart(table, reopenIfClosed: true);
      if (mounted) {
        _showSnackBar('Your items were added to the existing table order.');
      }
    } else {
      _showSnackBar(
        res['message']?.toString() ?? 'Failed to add items to the existing order.',
        isError: true,
      );
    }
  }

  /// Floor plan already updated via FloorPlanState → _onFloorPlanChanged().
  ///
  /// Also refreshes the currently open cart if another terminal released the
  /// table (e.g. completed or voided remotely) and there are no unsaved local edits.
  void _onLiveTableUpdated(Map<String, dynamic> data) {
    if (!mounted || AppModeController.instance.isOfflineMode) return;
    final open = _cartTable;
    if (open == null) return;
    final tableId = data['table_id'] != null
        ? AppConstants.parseInt(data['table_id'])
        : (data['id'] != null ? AppConstants.parseInt(data['id']) : 0);
    if (tableId != open.id) return;

    final status = data['status']?.toString() ?? '';
    final hasActiveOrder =
        data['has_active_order'] == true || data['has_active_order'] == 1;
    final wasReleased =
        status == 'Available' ||
        (data.containsKey('has_active_order') && !hasActiveOrder);

    if (wasReleased &&
        _cartState.activeOrderId != null &&
        !_cartState.hasLocalEdits) {
      _reloadOpenTableCart(open);
    }
  }

  /// Pulls the open table's order again after it changed on the server (e.g. Sub-terminal clicked Kitchen In).
  /// Coalesces multiple rapid updates for the same table via single-flight + pending re-check.
  Future<void> _reloadOpenTableCart(TableModel table) async {
    if (_reloadTableInFlightId == table.id) {
      _reloadTableQueued = table;
      return;
    }
    _reloadTableInFlightId = table.id;
    TableModel? target = table;
    try {
      while (target != null && mounted) {
        final currentTarget = target;
        _reloadTableQueued = null;
        if (_cartTable?.id != currentTarget.id || _cartState.hasLocalEdits) {
          break;
        }
        await _openTableCart(currentTarget, reopenIfClosed: false);
        target = _reloadTableQueued;
      }
    } finally {
      _reloadTableInFlightId = null;
      _reloadTableQueued = null;
    }
  }

  // ── HELPERS ──────────────────────────────────────────────────

  _TableCartState _stateFor(int tableId) => _cartState;

  _TableCartState? get _currentCartState =>
      _cartTable != null ? _stateFor(_cartTable!.id) : null;

  List<_DineInCartItem> get _currentCart => _currentCartState?.items ?? [];

  String get _currentDiscountType => _currentCartState?.discountType ?? 'none';

  double get _currentDiscountValue => _currentCartState?.discountValue ?? 0.0;

  List<AppliedCouponEntry> get _currentAppliedCoupons =>
      _currentCartState?.appliedCoupons ?? const [];

  double get _subtotal => _currentCart.fold(0.0, (s, i) => s + i.total);

  List<OrderPricingItem> _buildPricingItemsFor(List<_DineInCartItem> items) {
    return items.map((item) {
      final hist = item.historicalTaxSnapshot;
      if (hist != null) {
        if (!hist.productTaxEnabled) {
          return OrderPricingItem(
            productId: item.product.id > 0 ? item.product.id : null,
            lineSubtotal: item.total,
            productTaxEnabled: false,
          );
        }
        final histComps = hist.taxes
            .map(
              (t) => TaxItemModel(
                id: t.taxId,
                name: t.name,
                percentage: t.percentage,
                isDefault: t.isDefault,
              ),
            )
            .toList(growable: false);
        return OrderPricingItem(
          productId: item.product.id > 0 ? item.product.id : null,
          lineSubtotal: item.total,
          productTaxEnabled: true,
          productTaxType: hist.productTaxType,
          productTaxId: hist.productTaxId,
          productTaxGroupId: hist.productTaxGroupId,
          productTaxName: hist.productTaxName,
          productTaxPercentage: hist.productTaxPercentage,
          productTaxComponents: histComps.isNotEmpty
              ? histComps
              : [
                  TaxItemModel(
                    id: hist.productTaxId,
                    name: hist.productTaxName ?? 'Product Tax',
                    percentage: hist.productTaxPercentage ?? 0.0,
                  ),
                ],
        );
      }
      return OrderPricingItem.fromProduct(
        item.product,
        lineSubtotal: item.total,
        productBasedTaxEnabled: _productBasedTaxEnabled,
        availableTaxes: _availableTaxes,
        availableTaxGroups: _availableTaxGroups,
      );
    }).toList();
  }

  List<OrderPricingItem> get _pricingItems => _buildPricingItemsFor(_currentCart);

  OrderPricingBreakdown get _pricing => OrderPricing.computeTotals(
    subtotal: _subtotal,
    normalDiscountType: _currentDiscountType,
    normalDiscountValue: _currentDiscountValue,
    taxPercentage: _taxPercentage,
    taxGroup: _activeTaxGroup,
    coupons: _currentAppliedCoupons,
    roundOffEnabled: _roundOffEnabled,
    roundOffType: _roundOffType,
    roundOffValue: _roundOffValue,
    items: _pricingItems,
    productBasedTaxEnabled:
        _productBasedTaxEnabled ||
        _currentCart.any(
          (i) => i.historicalTaxSnapshot?.productTaxEnabled == true,
        ),
  );

  double get _discountAmount => _pricing.normalDiscountAmount;

  double get _couponDiscountAmount => _pricing.couponDiscountAmount;

  double get _taxableSubtotal => _pricing.taxableSubtotal;

  double get _taxAmount => _pricing.taxAmount;

  double get _totalIncludingGst => _pricing.totalIncludingGst;

  double get _grandTotal => _pricing.grandTotal;

  // ── COUPON REVALIDATION & ACTIONS ────────────────────────────

  /// Clears any Normal Discount and Coupon when products are added or removed
  /// in a Dine-In cart whose order has already been moved to Kitchen In.
  String? _clearDiscountsOnKitchenInCartEdit(_TableCartState cartState) {
    if (!cartState.isMovedToKitchenIn) return null;

    final hadNormalDiscount =
        cartState.discountType != 'none' || cartState.discountValue > 0;
    final hadCoupon = cartState.appliedCoupons.isNotEmpty;
    if (!hadNormalDiscount && !hadCoupon) return null;

    cartState.discountType = 'none';
    cartState.discountValue = 0.0;
    cartState.appliedCoupons = [];
    cartState.hasLocalEdits = true;

    if (hadNormalDiscount && hadCoupon) {
      return 'Discount and coupon removed because items were modified after Kitchen In.';
    } else if (hadNormalDiscount) {
      return 'Discount removed because items were modified after Kitchen In.';
    }
    return 'Coupon removed because items were modified after Kitchen In.';
  }

  void _handlePostItemMutation(
    _TableCartState cartState,
    String? removedMsg,
  ) {
    if (removedMsg != null) {
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        _showSnackBar(removedMsg);
      }
    } else {
      _revalidateTableCoupon(cartState);
    }
  }

  bool _revalidateTableCoupon(
    _TableCartState cartState, {
    bool showPopupOnInvalid = true,
  }) {
    if (cartState.appliedCoupons.isEmpty) return true;
    if (cartState.items.isEmpty) {
      setState(() => cartState.appliedCoupons = []);
      return true;
    }

    final itemsPayload = _buildPricingItemsFor(cartState.items);
    final hasProductTaxInCart = _productBasedTaxEnabled ||
        cartState.items.any(
          (i) => i.historicalTaxSnapshot?.productTaxEnabled == true,
        );
    final validList = <AppliedCouponEntry>[];
    final droppedNames = <String>[];
    CouponValidationResult? lastFailure;

    for (final entry in cartState.appliedCoupons) {
      var candidateQty = entry.quantity < 1 ? 1 : entry.quantity;
      var matched = false;
      while (candidateQty >= 1) {
        final check = OrderPricing.validateCouponLocally(
          coupon: entry.coupon,
          subtotal: cartState.subtotal,
          totalQuantity: cartState.totalQuantity,
          normalDiscountType: cartState.discountType,
          normalDiscountValue: cartState.discountValue,
          existingCoupons: validList,
          targetQuantity: candidateQty,
          taxPercentage: _taxPercentage,
          taxGroup: _activeTaxGroup,
          items: itemsPayload,
          productBasedTaxEnabled: hasProductTaxInCart,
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
        validList.length != cartState.appliedCoupons.length ||
        Iterable.generate(validList.length).any(
          (i) => validList[i].quantity != cartState.appliedCoupons[i].quantity,
        );
    if (changed) {
      setState(() {
        cartState.appliedCoupons = validList;
        cartState.hasLocalEdits = true;
      });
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

  Future<void> _openApplyCouponDialog(_TableCartState cartState) async {
    if (cartState.items.isEmpty) return;
    final normAmt = OrderPricing.computeNormalDiscount(
      subtotal: cartState.subtotal,
      discountType: cartState.discountType,
      discountValue: cartState.discountValue,
    );
    final chosen = await showApplyMultiCouponDialog(
      context,
      subtotal: cartState.subtotal,
      totalQuantity: cartState.totalQuantity,
      normalDiscountType: cartState.discountType,
      normalDiscountValue: cartState.discountValue,
      normalDiscountAmount: normAmt,
      taxPercentage: _taxPercentage,
      taxGroup: _activeTaxGroup,
      items: _buildPricingItemsFor(cartState.items),
      initialCoupons: cartState.appliedCoupons,
    );
    if (chosen != null && mounted) {
      setState(() {
        cartState.appliedCoupons = chosen;
        cartState.hasLocalEdits = true;
      });
    }
  }

  // ── DATA FETCH ───────────────────────────────────────────────

  /// The floor plan and this screen's settings.
  ///
  /// Floors and tables come from FloorPlanState (in-memory), so opening
  /// Dine-In after the first load is always instant — no API call.
  /// Settings (tax, columns, images) are still read from SettingsService.
  Future<void> _fetchDineInData() async {
    setState(() => _isLoading = true);

    await SettingsService.instance.ensureMultiTaxCacheLoaded();
    final activeGroup = SettingsService.instance.getActiveTaxGroupSync();
    final tax = await SettingsService.instance.getTaxPercentage();
    final pTaxEnabled = await SettingsService.instance.getProductBasedTaxEnabled();
    final localTaxes = await SettingsService.instance.getLocalTaxes();
    final localGroups = await SettingsService.instance.getLocalTaxGroups();
    final roundOff = await SettingsService.instance.getRoundOffSettings();
    final cols = await SettingsService.instance.getProductGridColumns();
    final showImages = await SettingsService.instance.getShowProductImages();
    final viewPref = await SettingsService.instance.getDineInTableView();
    final showQr = await SettingsService.instance.getShowPrintQrInCart();
    final qrOrderType = await SettingsService.instance.getQrOrderType();

    await FloorPlanState.instance.ensureLoaded();

    if (!mounted) return;

    final floorState = FloorPlanState.instance;
    final floors = floorState.floors;

    setState(() {
      _activeTaxGroup = activeGroup;
      _taxPercentage = tax;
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
      _qrOrderType = qrOrderType;
      _isFloorPlanView = (viewPref == SettingsService.kDineInViewFloorPlan);
      _floors = floors;
      if (_floors.isNotEmpty && _selectedFloor == null) {
        _selectedFloor = _floors.first;
      }
      if (_selectedFloor != null) {
        _tables = floorState.tablesForFloor(_selectedFloor!.id);
      }
      _isLoading = false;
    });
  }

  /// Reads tables for the given floor from the shared in-memory FloorPlanState.
  ///
  /// No API call — the data is already in memory. Free navigation.
  void _loadTablesForFloor(int floorId) {
    final updated = FloorPlanState.instance.tablesForFloor(floorId);
    if (mounted) setState(() => _tables = updated);
  }

  /// When a table is tapped: check for active KitchenIn order and open cart.
  ///
  /// [reopenIfClosed] is false when this is a background refresh rather than a
  /// tap. The fetch takes a moment, and a cashier who closes the cart during it
  /// must not have it spring back open under them.
  Future<void> _openTableCart(
    TableModel table, {
    bool reopenIfClosed = true,
    int? initialPax,
  }) async {
    if (reopenIfClosed &&
        AppModeController.instance.isOfflineMode &&
        (TerminalService.instance.current?.isSub ?? false)) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.45),
        builder: (ctx) => Dialog(
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Stack(
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Subtle amber accent bar matching the app's restriction cards
                    Container(
                      height: 4,
                      color: const Color(0xFFF59E0B),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(28, 30, 28, 24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 68,
                            height: 68,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFFBEB),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFFFDE68A),
                                width: 1.5,
                              ),
                            ),
                            child: const Icon(
                              Icons.table_restaurant_outlined,
                              size: 32,
                              color: Color(0xFFB45309),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: AppConstants.posBorderMedium,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.wifi_off_rounded,
                                  size: 13.5,
                                  color: AppConstants.posTextMedium,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'Sub-Terminal • Offline Mode',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppConstants.posTextDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Dine-In Not Available',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.inter(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: AppConstants.posTextDark,
                              letterSpacing: -0.3,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            'Primary POS Offline Mode does not support Dine-In ordering from Sub-Terminals.',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w400,
                              color: AppConstants.posTextMedium,
                              height: 1.5,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 18),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFFBEB),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFFDE68A)),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Padding(
                                  padding: EdgeInsets.only(top: 1),
                                  child: Icon(
                                    Icons.info_outline_rounded,
                                    size: 17,
                                    color: Color(0xFFB45309),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Please switch to Online Mode to use Dine-In functionality.',
                                    style: GoogleFonts.inter(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w500,
                                      color: const Color(0xFF92400E),
                                      height: 1.4,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 22),
                          SizedBox(
                            width: double.infinity,
                            height: 44,
                            child: ElevatedButton(
                              onPressed: () => Navigator.of(ctx).pop(),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppConstants.posGreen,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: Text(
                                'OK',
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                Positioned(
                  top: 10,
                  right: 10,
                  child: IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(ctx).pop(),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: AppConstants.posTextLight,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return;
    }

    if (reopenIfClosed && _openingTableId == table.id) return;

    final int seq = ++_openTableSeq;

    final prevCartState = _cartState;
    if (reopenIfClosed) {
      // Immediately clear previous temporary cart state before fetching the next table.
      if (mounted) {
        setState(() {
          _cartState = _TableCartState();
          _openingTableId = table.id;
        });
      }
    } else {
      if (_cartState.hasLocalEdits) return;
    }

    try {
      if (_catalog.status != ProductCatalogStatus.ready) {
        await _catalog.ensureLoaded();
      }
      if (!mounted || seq != _openTableSeq) return;
      if (!reopenIfClosed &&
          (_cartTable?.id != table.id || _cartState.hasLocalEdits)) {
        return;
      }

      final resolvedBizId =
          (table.businessId != null && table.businessId!.isNotEmpty)
          ? table.businessId!
          : (FloorPlanState.instance.currentBusinessId.isNotEmpty
                ? FloorPlanState.instance.currentBusinessId
                : null);

      // Load existing KitchenIn order for this table directly from backend API
      // (or local SQLite strictly when Offline Mode is explicitly selected).
      final existingRes = await OrderService.instance.getActiveOrderForTableResult(
        table.id,
        businessId: resolvedBizId,
      );
      if (!mounted || seq != _openTableSeq) return;
      if (existingRes['success'] != true) {
        if (reopenIfClosed && mounted) {
          setState(() {
            _cartState = prevCartState;
          });
          await showApiErrorPopupFromResult(context, existingRes);
        }
        return;
      }
      final existing = existingRes['order'] is Map
          ? Map<String, dynamic>.from(existingRes['order'] as Map)
          : null;
      if (!reopenIfClosed &&
          (_cartTable?.id != table.id || _cartState.hasLocalEdits)) {
        return;
      }

      // Validate that any returned order belongs to the currently requested table.
      final validatedExisting =
          (existing != null &&
              existing['table_id'] != null &&
              AppConstants.parseInt(existing['table_id']) != table.id)
          ? null
          : existing;

      final nextState = _TableCartState();

      if (validatedExisting != null) {
        // Restore items from existing order into fresh temporary cart state
        nextState.activeOrderId = validatedExisting['id'] != null
            ? AppConstants.parseInt(validatedExisting['id'])
            : null;
        nextState.activeOrderNumber =
            validatedExisting['order_number'] as String?;
        nextState.orderSource = validatedExisting['order_source']?.toString();
        nextState.paymentMethod =
            validatedExisting['payment_method']?.toString();
        nextState.businessId = validatedExisting['business_id']?.toString();
        final rawPax = validatedExisting['pax'];
        final existingPax =
            rawPax != null ? AppConstants.parseInt(rawPax) : null;
        nextState.pax = (existingPax != null && existingPax > 0)
            ? existingPax
            : (initialPax ?? 1);
        nextState.customerId = validatedExisting['customer_id'] != null
            ? AppConstants.parseInt(validatedExisting['customer_id'])
            : null;
        if (nextState.customerId == 0) nextState.customerId = null;
        nextState.customerName = validatedExisting['customer_name'] as String?;
        nextState.customerPhone =
            validatedExisting['customer_phone'] as String?;
        nextState.customerCredits = validatedExisting['customer_credits'] != null
            ? AppConstants.parseDouble(validatedExisting['customer_credits'])
            : null;
        nextState.customerPoints = validatedExisting['customer_points'] != null
            ? AppConstants.parseInt(validatedExisting['customer_points'])
            : null;

        final orderItems = validatedExisting['items'] as List<dynamic>? ?? [];
        for (final oi in orderItems) {
          if (oi is! Map) continue;
          final cartItem = _cartItemFromOrderLine(Map<String, dynamic>.from(oi));
          if (cartItem != null) {
            nextState.items.add(cartItem);
          }
        }

        // Restore discount & staged coupon
        nextState.discountType =
            validatedExisting['discount_type'] as String? ?? 'none';
        nextState.discountValue = AppConstants.parseDouble(
          validatedExisting['discount_value'],
        );
        nextState.appliedCoupons = AppliedCouponEntry.listFromOrderMap(
          validatedExisting,
        );
        nextState.serverHadCoupon =
            nextState.appliedCoupons.isNotEmpty ||
            validatedExisting['applied_coupon_id'] != null ||
            (validatedExisting['applied_coupon_code']
                    ?.toString()
                    .trim()
                    .isNotEmpty ??
                false);

        // What the kitchen already knows, straight from the order. Taken here
        // rather than tracked locally so a round a handheld sent, or one this
        // terminal sent before it was restarted, is never offered again.
        nextState.kitchenSent = kitchenSentFromOrder(validatedExisting);
        final committed = <String, int>{};
        for (final item in nextState.items) {
          final k = StockRecord.scopeKey(
            item.product.id,
            variationId: item.selectedVariation?.id,
          );
          committed[k] = (committed[k] ?? 0) + item.quantity;
        }
        nextState.committedScopeQty = committed;

        // Restore voided items (items reduced/voided after Kitchen In)
        final voidItemsRaw = validatedExisting['void_items'];
        if (voidItemsRaw is List) {
          for (final vi in voidItemsRaw) {
            if (vi is Map) {
              nextState.voidedItems.add(
                _DineInVoidItem.fromJson(Map<String, dynamic>.from(vi)),
              );
            }
          }
        }

        // This cart is now exactly the server's copy, so a later live update for
        // this table is free to replace it.
        nextState.hasLocalEdits = false;
        nextState.hasPriceEdits = false;
        nextState.expectedOrderId = nextState.activeOrderId;
        nextState.expectedRevisionNumber =
            AppConstants.parseInt(validatedExisting['revision_number'], 1);
        nextState.remoteConflictOrder = null;
        nextState.remoteConflictMessage = null;
      } else {
        // Empty API response or new open table: keep temporary cart completely clear.
        nextState.pax = initialPax ?? 1;
        nextState.expectedOrderId = null;
        nextState.expectedRevisionNumber = 0;
        nextState.remoteConflictOrder = null;
        nextState.remoteConflictMessage = null;
      }

      if (table.pax > 0 && (nextState.pax ?? 0) > table.pax) {
        nextState.pax = table.pax;
      }
      if ((nextState.pax ?? 0) < 1) {
        nextState.pax = 1;
      }

      setState(() {
        _cartState = nextState;
        _cartTable = table;
      });
    } finally {
      if (mounted && _openingTableId == table.id) {
        setState(() => _openingTableId = null);
      }
    }
  }

  /// Handles user tapping on a Dine-In table.
  /// If the table already has an active order (occupied), opens it directly.
  /// If Available, shows the TablePaxSelectionDialog to configure pax count before opening.
  /// Retrieves the table's Pax value directly from locally stored table data with zero API requests.
  Future<void> _handleTableTap(TableModel table) async {
    if (OfflineSyncService.instance.isSyncing) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Syncing is in progress. Please try after sync completes.',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            backgroundColor: const Color(0xFFB45309),
            duration: const Duration(seconds: 3),
          ),
        );
      return;
    }

    if (table.isPaymentCompleted) {
      setState(() {
        _cartState = _TableCartState();
        _cartTable = table;
      });
      return;
    }

    if (table.isInKitchen) {
      await _openTableCart(table);
      return;
    }

    // Retrieve table's Pax value directly from locally stored table data (zero network calls)
    int resolvedPax = table.pax;
    if (resolvedPax <= 0) {
      final cachedTable = FloorPlanState.instance.tableById(table.id);
      if (cachedTable != null && cachedTable.pax > 0) {
        resolvedPax = cachedTable.pax;
      } else {
        try {
          final localTables = await SettingsService.instance.getLocalTables();
          final match = localTables.where((t) => t.id == table.id).firstOrNull;
          if (match != null && match.pax > 0) {
            resolvedPax = match.pax;
          }
        } catch (_) {}
      }
    }

    const currentPax = 1;
    final selectedPax = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (_) => TablePaxSelectionDialog(
        tableName: table.tableName,
        floorName: table.floorName ?? _selectedFloor?.name,
        tablePax: resolvedPax,
        initialPax: currentPax,
        isEditing: false,
      ),
    );

    if (selectedPax != null && mounted) {
      await _openTableCart(table, initialPax: selectedPax);
    }
  }

  /// Rebuilds a line's chosen extras from the name the order stored.
  ///
  /// Modifiers survive a round trip only as `• Extra cheese (x2)` sub-lines
  /// inside `product_name` — the order tables have nowhere else to put them. A
  /// name that lists an extra the product no longer offers still restores it,
  /// as a free-standing entry: the customer ordered it, the kitchen was told
  /// about it, and dropping it here would make the line look changed.
  ///
  /// Combos are excluded because their components come from the product, not
  /// from a choice, and [_DineInCartItem.formattedName] regenerates them.
  static List<ProductModifierModel> _parseModifiersFromLines(
    Iterable<String> lines, {
    List<ProductModifierModel> knownModifiers = const [],
  }) {
    final restored = <ProductModifierModel>[];

    for (final raw in lines) {
      var line = raw.trim();
      if (line.isEmpty || line.startsWith('>')) continue;
      if (line.startsWith('•')) line = line.substring(1).trim();

      // "Extra cheese (x2)" — the count is how a modifier taken more than once
      // is stored, and each unit is its own entry in the cart.
      var count = 1;
      final match = RegExp(r'^(.*?)\s*\(x(\d+)\)$').firstMatch(line);
      if (match != null) {
        line = match.group(1)!.trim();
        count = int.tryParse(match.group(2)!) ?? 1;
      }
      if (line.isEmpty) continue;

      final known = knownModifiers.where((m) => m.name == line);
      final modifier = known.isNotEmpty
          ? known.first
          : ProductModifierModel(name: line, price: 0);

      for (var i = 0; i < count; i++) {
        restored.add(modifier);
      }
    }

    return restored;
  }

  static List<ProductModifierModel> _modifiersFromStoredName(
    ProductModel product,
    String storedName,
  ) {
    if (product.isCombo) return const [];
    return _parseModifiersFromLines(
      storedName.split('\n').skip(1),
      knownModifiers: product.modifiers,
    );
  }

  /// Restores a single order item line into a temporary [_DineInCartItem].
  /// Uses the loaded product catalogue when available, and parses combo/modifier
  /// sub-lines into structured stub models when off-catalogue so rendering and
  /// [kitchenKey] remain intact.
  _DineInCartItem? _cartItemFromOrderLine(Map<String, dynamic> oi) {
    final productId =
        oi['product_id'] != null ? AppConstants.parseInt(oi['product_id']) : null;
    final productName = oi['product_name'] as String? ?? 'Product';
    final qty = AppConstants.parseInt(oi['quantity'], 1);
    if (qty <= 0) return null;

    final rawPrice = AppConstants.parseDouble(oi['price']);
    final rawTotal = oi['total'] != null ? AppConstants.parseDouble(oi['total']) : 0.0;
    final price = (rawPrice > 0 || rawTotal <= 0) ? rawPrice : (rawTotal / qty);
    final explicitBase =
        oi['base_price'] != null ? AppConstants.parseDouble(oi['base_price']) : null;
    final isOverridden =
        oi['is_price_overridden'] == true || oi['is_price_overridden'] == 1;
    final origBase = oi['original_base_price'] != null
        ? AppConstants.parseDouble(oi['original_base_price'])
        : null;

    final rawModList = (oi['modifiers'] is List) ? oi['modifiers'] as List : const [];
    final structuredMods = rawModList
        .whereType<Map>()
        .map((m) => SelectedModifierEntry.fromJson(Map<String, dynamic>.from(m)))
        .toList();
    final rawComboList =
        (oi['combo_items'] is List) ? oi['combo_items'] as List : const [];
    final storedProductType = oi['product_type']?.toString();
    final parsedTaxSnap = ItemTaxBreakdown.tryParse(oi['tax_breakdown']);
    final itemNote = normalizeItemNote(oi['notes']?.toString());

    final match =
        (productId == null || productId <= 0) ? null : _catalog.productById(productId);

    final varId = oi['variation_id'] != null
        ? AppConstants.parseInt(oi['variation_id'])
        : 0;
    ProductVariationModel? restoredVar;
    if (varId > 0) {
      restoredVar = match?.findVariationById(varId);
      if (restoredVar == null) {
        final rawVarOpts = oi['variation_options_json'];
        final parsedOpts = <VariationOptionModel>[];
        if (rawVarOpts is List) {
          for (final o in rawVarOpts) {
            if (o is Map) {
              parsedOpts.add(
                VariationOptionModel.fromJson(Map<String, dynamic>.from(o)),
              );
            }
          }
        }
        final vLabel = oi['variation_label']?.toString().trim() ?? '';
        restoredVar = ProductVariationModel(
          id: varId,
          productId: productId ?? 0,
          variationKey: '',
          combinationLabel: vLabel,
          sku: oi['variation_sku']?.toString() ?? '',
          barcode: oi['variation_barcode']?.toString(),
          price: explicitBase ?? price,
          options: parsedOpts,
        );
      }
    }

    // Structured historical snapshot (normal w/ modifiers or combo w/ per-item modifiers)
    if (structuredMods.isNotEmpty ||
        rawComboList.isNotEmpty ||
        storedProductType == 'combo') {
      final normalizedFirstLine = productName
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n')
          .split('\n')
          .first
          .trim();
      final isComboOrder = storedProductType == 'combo' ||
          rawComboList.isNotEmpty ||
          structuredMods.any(
            (m) => m.includedProductId != null || m.includedProductName != null,
          );

      if (isComboOrder) {
        final comboConfigs = <SelectedComboItemConfig>[];
        if (rawComboList.isNotEmpty) {
          for (final rawCi in rawComboList) {
            if (rawCi is! Map) continue;
            final ciId = AppConstants.parseInt(rawCi['product_id'] ?? rawCi['id']);
            final ciName = (rawCi['name'] ?? 'Item').toString();
            final ciPrice = AppConstants.parseDouble(rawCi['base_price'] ?? rawCi['price']);
            final ciMods = structuredMods
                .where(
                  (m) =>
                      (ciId > 0 && m.includedProductId == ciId) ||
                      (m.includedProductName == ciName),
                )
                .toList();
            comboConfigs.add(
              SelectedComboItemConfig(
                includedProduct: ProductModel(
                  id: ciId,
                  name: ciName,
                  price: ciPrice,
                  categoryName: '',
                ),
                selectedModifiers: ciMods,
              ),
            );
          }
        } else if (match != null && match.comboItems.isNotEmpty) {
          for (final ci in match.comboItems) {
            final ciMods = structuredMods
                .where(
                  (m) =>
                      m.includedProductId == ci.id ||
                      m.includedProductName == ci.name,
                )
                .toList();
            comboConfigs.add(
              SelectedComboItemConfig(
                includedProduct: ci,
                selectedModifiers: ciMods,
              ),
            );
          }
        } else {
          // Group mods by included_product
          final grouped = <String, List<SelectedModifierEntry>>{};
          final idsByKey = <String, int>{};
          final pricesByKey = <String, double>{};
          for (final m in structuredMods) {
            final incName = m.includedProductName ?? 'Combo Item';
            final key = '${m.includedProductId ?? 0}|$incName';
            grouped.putIfAbsent(key, () => []).add(m);
            idsByKey[key] = m.includedProductId ?? 0;
            pricesByKey[key] = m.includedProductPrice ?? 0.0;
          }
          grouped.forEach((key, mods) {
            comboConfigs.add(
              SelectedComboItemConfig(
                includedProduct: ProductModel(
                  id: idsByKey[key] ?? 0,
                  name: key.split('|').skip(1).join('|'),
                  price: pricesByKey[key] ?? 0.0,
                  categoryName: '',
                ),
                selectedModifiers: mods,
              ),
            );
          });
        }

        final targetProduct = match ??
            ProductModel(
              id: productId ?? 0,
              name: normalizedFirstLine.isNotEmpty ? normalizedFirstLine : productName,
              price: explicitBase ?? price,
              categoryName: '',
              productType: 'combo',
              comboItems: comboConfigs.map((c) => c.includedProduct).toList(),
            );

        return _DineInCartItem(
          product: targetProduct.isCombo
              ? targetProduct
              : targetProduct.copyWith(productType: 'combo'),
          quantity: qty,
          customPrice: price,
          isPriceOverridden: isOverridden,
          comboSelections: comboConfigs,
          isHistoricalSnapshot: true,
          historicalFormattedName: isOverridden ? null : productName,
          explicitBasePrice: explicitBase,
          originalBasePrice: origBase,
          adjustedBasePrice: isOverridden ? explicitBase : null,
          historicalTaxSnapshot: parsedTaxSnap,
          notes: itemNote,
        );
      }

      final targetProduct = match ??
          ProductModel(
            id: productId ?? 0,
            name: normalizedFirstLine.isNotEmpty ? normalizedFirstLine : productName,
            price: explicitBase ?? price,
            categoryName: '',
          );
      return _DineInCartItem(
        product: targetProduct,
        selectedVariation: restoredVar,
        quantity: qty,
        customPrice: price,
        isPriceOverridden: isOverridden,
        modifierEntries: structuredMods,
        isHistoricalSnapshot: true,
        historicalFormattedName: isOverridden ? null : productName,
        explicitBasePrice: explicitBase,
        originalBasePrice: origBase,
        adjustedBasePrice: isOverridden ? explicitBase : null,
        historicalTaxSnapshot: parsedTaxSnap,
        notes: itemNote,
      );
    }

    if (match != null) {
      return _DineInCartItem(
        product: match,
        selectedVariation: restoredVar,
        quantity: qty,
        customPrice: price,
        isPriceOverridden: isOverridden,
        selectedModifiers: _modifiersFromStoredName(match, productName),
        historicalFormattedName: restoredVar != null ? productName : null,
        explicitBasePrice: explicitBase ?? restoredVar?.price,
        originalBasePrice: origBase,
        adjustedBasePrice: isOverridden ? explicitBase : null,
        historicalTaxSnapshot: parsedTaxSnap,
        notes: itemNote,
      );
    }

    final normalizedName =
        productName.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    final lines = normalizedName.split('\n');
    if (lines.length > 1) {
      final baseName = lines.first.trim();
      final subLines =
          lines.skip(1).map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
      final hasComboLines = subLines.any((l) => l.startsWith('>'));
      final hasModLines = subLines.any((l) => l.startsWith('•'));

      if (baseName.isNotEmpty &&
          hasComboLines &&
          !hasModLines &&
          subLines.every((l) => l.startsWith('>'))) {
        final combos = subLines
            .map(
              (l) => ProductModel(
                id: 0,
                name: l.substring(1).trim(),
                price: 0,
                categoryName: '',
              ),
            )
            .toList();
        final candidate = _DineInCartItem(
          product: ProductModel(
            id: productId ?? 0,
            name: baseName,
            price: price,
            categoryName: '',
            productType: 'combo',
            comboItems: combos,
          ),
          quantity: qty,
          customPrice: price,
          selectedModifiers: const [],
          notes: itemNote,
        );
        if (candidate.formattedName.trim() == normalizedName) {
          return candidate;
        }
      } else if (baseName.isNotEmpty && hasModLines && !hasComboLines) {
        final mods = _parseModifiersFromLines(subLines);
        if (mods.isNotEmpty) {
          final candidate = _DineInCartItem(
            product: ProductModel(
              id: productId ?? 0,
              name: baseName,
              price: price,
              categoryName: '',
              productType: 'modifier',
            ),
            quantity: qty,
            customPrice: price,
            selectedModifiers: mods,
            notes: itemNote,
          );
          if (candidate.formattedName.trim() == normalizedName) {
            return candidate;
          }
        }
      }
    }

    return _DineInCartItem(
      product: ProductModel(
        id: productId ?? 0,
        name: productName,
        price: price,
        categoryName: '',
      ),
      selectedVariation: restoredVar,
      quantity: qty,
      customPrice: price,
      // The stub's name already carries the sub-lines verbatim, so
      // rebuilding them from modifiers would print each one twice.
      selectedModifiers: const [],
      notes: itemNote,
    );
  }

  void _closeCart() {
    setState(() {
      _cartTable = null;
      _cartState = _TableCartState();
      _openingTableId = null;
      _openTableSeq++;
    });
  }

  void _showTableQrDialog(TableModel table) async {
    final targetTable = _cartTable ?? table;
    final activeOrderId = _cartState.activeOrderId;
    final bizId = (targetTable.businessId != null && targetTable.businessId!.isNotEmpty)
        ? targetTable.businessId!
        : (FloorPlanState.instance.currentBusinessId.isNotEmpty
            ? FloorPlanState.instance.currentBusinessId
            : await SettingsService.resolveCurrentBusinessId());
    final baseUrl = await SettingsService.instance.getDynamicQrBaseUrl();

    if (!mounted) return;
    SmartOrderQrDialog.show(
      context: context,
      title: '${targetTable.tableName} · Dynamic Ordering QR',
      subtitle: 'Dynamic QR · Scan to order from ${targetTable.tableName} (${targetTable.floorName ?? "Dine-In Area"})',
      fetchQr: () => SettingsService.instance.createDynamicTableQR(
        targetTable.id,
        businessId: bizId,
        orderId: activeOrderId,
        baseUrl: baseUrl,
      ),
      defaultUrl: '',
      requireDynamicToken: true,
      placardTitle: targetTable.tableName,
      placardSubtitle: (targetTable.floorName != null && targetTable.floorName!.isNotEmpty)
          ? 'Floor: ${targetTable.floorName}'
          : 'Dine-In Area',
      placardType: 'SMART ORDERING TABLE PLACARD',
      fileNamePrefix: 'table-${targetTable.id}-dynamic-qr',
      infoText: 'Scan with your mobile device to view the menu and place Dine-In orders for ${targetTable.tableName}. This QR code expires once your order is completed.',
    );
  }

  Future<void> _voidDineInOrder(TableModel table, _TableCartState cartState) async {
    final orderNumber = cartState.activeOrderNumber ?? 'ORD-${table.tableName.replaceAll(' ', '')}';
    final voidSummaries = cartState.voidedItems
        .map(
          (i) => VoidItemSummary(
            productName: i.productName,
            quantity: i.quantity,
            comboItemNames: i.comboItemNames,
            modifierNames: i.modifierNames,
          ),
        )
        .toList(growable: false);

    final confirmed = await OrderVoidHelper.showVoidOrderConfirmDialog(
      context,
      orderNumber: orderNumber,
      tableName: table.tableName,
      voidedItems: voidSummaries,
    );
    if (!confirmed) return;

    final orderId = cartState.activeOrderId ?? table.activeOrderId;
    await OrderVoidHelper.voidKitchenInOrder(
      order: {
        if (orderId != null && orderId != 0) 'id': orderId,
        'order_number': orderNumber,
        'order_type': 'DineIn',
        'table_id': table.id,
        'table_name': table.tableName,
        'pax': cartState.pax ?? 1,
      },
      primaryBusinessId: cartState.businessId,
      secondaryBusinessId: table.businessId,
      localFallbackItemsBuilder: (_) {
        final fallback = <ReceiptItem>[];

        // Priority 2: cartState.kitchenSent (frontend's record of confirmed kitchen sent items)
        if (cartState.kitchenSent.isNotEmpty) {
          var idx = 0;
          for (final entry in cartState.kitchenSent.entries) {
            if (entry.value <= 0) continue;
            final matching = cartState.items.cast<_DineInCartItem?>().firstWhere(
                  (i) => i?.kitchenKey == entry.key,
                  orElse: () => null,
                );
            if (matching != null) {
              fallback.add(
                ReceiptItem.fromOrderItem({
                  'id': idx,
                  'product_id': matching.product.id,
                  'category_id': matching.product.categoryId,
                  'label_printer_enabled': matching.product.labelPrinterEnabled,
                  'product_name': matching.formattedName,
                  'quantity': entry.value,
                  'price': matching.unitPrice,
                  'line_total': matching.unitPrice * entry.value,
                }, idx++),
              );
            } else {
              final parts = entry.key.split('|');
              final pId = parts.isNotEmpty ? int.tryParse(parts[0]) : null;
              final pName = parts.length > 1 ? parts[1] : 'Item';
              final pPrice = parts.length > 2 ? double.tryParse(parts[2]) ?? 0.0 : 0.0;
              final catalogMatch =
                  pId != null ? ProductCatalog.instance.productById(pId) : null;
              final catId = catalogMatch?.categoryId;
              fallback.add(
                ReceiptItem.fromOrderItem({
                  'id': idx,
                  'product_id': pId,
                  'category_id': catId,
                  'label_printer_enabled': catalogMatch?.labelPrinterEnabled,
                  'product_name': pName,
                  'quantity': entry.value,
                  'price': pPrice,
                  'line_total': pPrice * entry.value,
                }, idx++),
              );
            }
          }
        }

        // Priority 3: fallback to cartState.items if order had items
        if (fallback.isEmpty && cartState.items.isNotEmpty) {
          for (var i = 0; i < cartState.items.length; i++) {
            final item = cartState.items[i];
            if (item.quantity > 0) {
              fallback.add(
                ReceiptItem.fromOrderItem({
                  'id': i,
                  'product_id': item.product.id,
                  'category_id': item.product.categoryId,
                  'label_printer_enabled': item.product.labelPrinterEnabled,
                  'product_name': item.formattedName,
                  'quantity': item.quantity,
                  'price': item.unitPrice,
                  'line_total': item.unitPrice * item.quantity,
                }, i),
              );
            }
          }
        }

        return fallback;
      },
    );

    // 3. Clear temporary cart state
    _closeCart();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Order #$orderNumber for ${table.tableName} has been voided.'),
          backgroundColor: AppConstants.posRed,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  // ── CART OPERATIONS ──────────────────────────────────────────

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
    ProductVariationModel? selectedVariation,
  ]) {
    _addLineToCart(
      product,
      chosenModifiers: chosenModifiers,
      quantity: quantity,
      selectedVariation: selectedVariation,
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
    if (_cartTable == null) return;
    if (!StockStore.instance.isProductSellable(product)) return;
    if (selectedVariation != null) {
      if (!StockStore.instance.isProductSellable(
        product,
        variation: selectedVariation,
      )) {
        _showSnackBar(
          StockStore.instance.isProductOutOfStock(
            product,
            variation: selectedVariation,
          )
              ? '${product.name} (${selectedVariation.displayLabel}) is out of stock.'
              : '${product.name} (${selectedVariation.displayLabel}) is inactive.',
          isError: true,
        );
        return;
      }
      if (selectedVariation.trackStock) {
        final currentInCart = _getVariationQty(product.id, selectedVariation.id);
        final scopeKey = StockRecord.scopeKey(
          product.id,
          variationId: selectedVariation.id,
        );
        final committed = _cartState.committedScopeQty[scopeKey] ?? 0;
        final remainingInStocks = StockStore.instance.effectiveAvailableStock(
              product,
              variation: selectedVariation,
            ) ??
            0;
        final maxAvailable = committed + remainingInStocks;
        if (currentInCart + quantity > maxAvailable) {
          _showSnackBar(
            'Cannot add more "${product.name} (${selectedVariation.displayLabel})". Only $remainingInStocks additional available in stock ($currentInCart already on table).',
            isError: true,
          );
          return;
        }
      }
    } else if (product.trackStock) {
      final currentInCart = _getQty(product.id);
      final scopeKey = StockRecord.scopeKey(product.id);
      final committed = _cartState.committedScopeQty[scopeKey] ?? 0;
      final remainingInStocks =
          StockStore.instance.effectiveAvailableStock(product) ?? 0;
      final maxAvailable = committed + remainingInStocks;
      if (currentInCart + quantity > maxAvailable) {
        _showSnackBar(
          'Cannot add more "${product.name}". Only $remainingInStocks additional available in stock ($currentInCart already on table).',
          isError: true,
        );
        return;
      }
    }
    final state = _stateFor(_cartTable!.id);
    String? removedMsg;
    setState(() {
      state.hasLocalEdits = true;
      final items = state.items;

      final incoming = _DineInCartItem(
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

      final idx = items.indexWhere((c) => c.signature == incoming.signature);
      if (idx >= 0) {
        items[idx].quantity += quantity;
      } else {
        items.add(incoming);
      }
      removedMsg = _clearDiscountsOnKitchenInCartEdit(state);
    });
    _handlePostItemMutation(state, removedMsg);
  }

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
          final double effectiveBase = selectedVariation?.price ?? product.price;
          final double totalPrice = effectiveBase + modTotal;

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
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        'Adjust modifier quantities below:',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                                          fontWeight: FontWeight.w600,
                                          color: currentQty > 0
                                              ? AppConstants.posTextDark
                                              : AppConstants.posTextMedium,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                      Text(
                                        '+${formatCurrency(mod.price)} each',
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          color: const Color(0xFF8B5CF6),
                                          fontWeight: FontWeight.w600,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const Spacer(),
                      Text(
                        formatCurrency(totalPrice),
                        style: GoogleFonts.inter(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posGreen,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                  style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                  _addToCart(product, finalSelectedMods, 1, selectedVariation);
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
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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

  /// Tops up one cart line.
  ///
  /// Line-based, not product-based: with two configurations of the same product
  /// in the cart, "+" on the second row must grow that row rather than the
  /// first one — or add a third row at the default configuration.
  void _incrementLine(_DineInCartItem item) {
    if (_cartTable == null) return;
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
        final scopeKey = StockRecord.scopeKey(item.product.id, variationId: selVar.id);
        final committed = _cartState.committedScopeQty[scopeKey] ?? 0;
        final remainingInStocks = StockStore.instance.effectiveAvailableStock(
              item.product,
              variation: selVar,
            ) ??
            0;
        final maxAvailable = committed + remainingInStocks;
        if (currentInCart + 1 > maxAvailable) {
          _showSnackBar(
            'Cannot add more "${item.product.name} (${selVar.displayLabel})". Only $remainingInStocks additional available in stock.',
            isError: true,
          );
          return;
        }
      }
    } else if (item.product.trackStock) {
      final currentInCart = _getQty(item.product.id);
      final scopeKey = StockRecord.scopeKey(item.product.id);
      final committed = _cartState.committedScopeQty[scopeKey] ?? 0;
      final remainingInStocks =
          StockStore.instance.effectiveAvailableStock(item.product) ?? 0;
      final maxAvailable = committed + remainingInStocks;
      if (currentInCart + 1 > maxAvailable) {
        _showSnackBar(
          'Cannot add more "${item.product.name}". Only $remainingInStocks additional available in stock.',
          isError: true,
        );
        return;
      }
    }
    final state = _stateFor(_cartTable!.id);
    String? removedMsg;
    setState(() {
      state.hasLocalEdits = true;
      item.quantity++;
      removedMsg = _clearDiscountsOnKitchenInCartEdit(state);
    });
    _handlePostItemMutation(state, removedMsg);
  }

  void _decrementLine(_DineInCartItem item) {
    if (_cartTable == null) return;
    final state = _stateFor(_cartTable!.id);
    String? removedMsg;
    setState(() {
      state.hasLocalEdits = true;
      if (item.quantity > 1) {
        item.quantity--;
      } else {
        state.items.remove(item);
      }
      removedMsg = _clearDiscountsOnKitchenInCartEdit(state);
    });
    _handlePostItemMutation(state, removedMsg);
  }

  void _removeLine(_DineInCartItem item) {
    if (_cartTable == null) return;
    final state = _stateFor(_cartTable!.id);
    String? removedMsg;
    setState(() {
      state.hasLocalEdits = true;
      state.items.remove(item);
      removedMsg = _clearDiscountsOnKitchenInCartEdit(state);
    });
    _handlePostItemMutation(state, removedMsg);
  }

  int? _maxQtyForLine(_DineInCartItem item) {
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
      final scopeKey = StockRecord.scopeKey(item.product.id, variationId: selVar.id);
      final committed = _cartState.committedScopeQty[scopeKey] ?? 0;
      final remainingInStocks = StockStore.instance.effectiveAvailableStock(
            item.product,
            variation: selVar,
          ) ??
          0;
      final remaining = (committed + remainingInStocks) - otherInCart;
      return remaining > item.quantity ? remaining : item.quantity;
    }
    if (!item.product.trackStock) return null;
    final otherInCart = _getQty(item.product.id) - item.quantity;
    final scopeKey = StockRecord.scopeKey(item.product.id);
    final committed = _cartState.committedScopeQty[scopeKey] ?? 0;
    final remainingInStocks =
        StockStore.instance.effectiveAvailableStock(item.product) ?? 0;
    final remaining = (committed + remainingInStocks) - otherInCart;
    return remaining > item.quantity ? remaining : item.quantity;
  }

  void _setLineQuantity(_DineInCartItem item, int newQty) {
    if (_cartTable == null || newQty < 1) return;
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
          final scopeKey =
              StockRecord.scopeKey(item.product.id, variationId: selVar.id);
          final committed = _cartState.committedScopeQty[scopeKey] ?? 0;
          final remainingInStocks = StockStore.instance.effectiveAvailableStock(
                item.product,
                variation: selVar,
              ) ??
              0;
          final maxAvailable = committed + remainingInStocks;
          if (otherInCart + newQty > maxAvailable) {
            _showSnackBar(
              'Cannot add more "${item.product.name} (${selVar.displayLabel})". Only $remainingInStocks additional available in stock.',
              isError: true,
            );
            return;
          }
        }
      } else if (item.product.trackStock) {
        final otherInCart = _getQty(item.product.id) - item.quantity;
        final scopeKey = StockRecord.scopeKey(item.product.id);
        final committed = _cartState.committedScopeQty[scopeKey] ?? 0;
        final remainingInStocks =
            StockStore.instance.effectiveAvailableStock(item.product) ?? 0;
        final maxAvailable = committed + remainingInStocks;
        if (otherInCart + newQty > maxAvailable) {
          _showSnackBar(
            'Cannot add more "${item.product.name}". Only $remainingInStocks additional available in stock.',
            isError: true,
          );
          return;
        }
      }
    }
    if (newQty == item.quantity) return;
    final state = _stateFor(_cartTable!.id);
    String? removedMsg;
    setState(() {
      state.hasLocalEdits = true;
      item.quantity = newQty;
      removedMsg = _clearDiscountsOnKitchenInCartEdit(state);
    });
    _handlePostItemMutation(state, removedMsg);
  }

  /// Quantity badge on a product card: the total across every configuration of
  /// that product, since the card represents the product, not one cart line.
  int _getQty(int id) {
    if (_cartTable == null) return 0;
    return _stateFor(_cartTable!.id)
        .items
        .where((i) => i.product.id == id)
        .fold(0, (s, i) => s + i.quantity);
  }

  int _getVariationQty(int productId, int variationId) {
    if (_cartTable == null) return 0;
    return _stateFor(_cartTable!.id)
        .items
        .where(
          (i) => i.product.id == productId && i.selectedVariation?.id == variationId,
        )
        .fold(0, (s, i) => s + i.quantity);
  }

  // ── SNACKBAR ─────────────────────────────────────────────────

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    if (isError &&
        ApiErrorToaster.showIfStandardFailure(context, message: message)) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: GoogleFonts.inter(color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
        backgroundColor: isError ? AppConstants.posRed : AppConstants.posGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ── KITCHEN IN ───────────────────────────────────────────────

  /// Rereads what the kitchen knows about a table's order.
  ///
  /// The Kitchen In button is a comparison against this, so it is refreshed
  /// from the server after every press rather than being adjusted locally by
  /// what was just sent. The two differ exactly when it matters: a ticket that
  /// failed to print advanced nothing, and a button that had optimistically
  /// gone grey would have quietly lost the round.
  ///
  /// Leaves the current state alone when the server cannot be reached.
  Future<void> _refreshKitchenSent(int tableId, int orderId) async {
    final sent = await OrderService.instance.getKitchenSentQuantities(orderId);
    if (sent == null || !mounted || _cartTable?.id != tableId) return;
    setState(() {
      _cartState.kitchenSent = sent;
      _cartState.hasLocalEdits = false;
    });
  }

  /// Saves the current cart onto this table's open order and prints whatever
  /// the kitchen has not been told about yet.
  ///
  /// The first press prints the whole order. Every press after it prints only
  /// what changed since the last one: added dishes and increased quantities on
  /// one ticket, reduced and deleted quantities as a VOID on another. What
  /// "changed" means is decided on the server by comparing the saved order with
  /// what the kitchen has been told, never by anything this screen remembers —
  /// which is what makes a second press with no edits in between print nothing
  /// at all, and a press after a handheld already sent the round print nothing
  /// twice.
  Future<void> _handleKitchenIn() async {
    if (_cartTable == null) return;
    if (_currentCart.isEmpty) {
      _showSnackBar('Cart is empty. Add items first.', isError: true);
      return;
    }

    final table = _cartTable!;
    final cartState = _stateFor(table.id);

    // The button is grey in this case, so this is a press on a dead control
    // rather than a mistake worth an error. Said out loud all the same: a tap
    // that does nothing and says nothing reads as a broken button.
    if (!cartState.hasPendingKitchenWork) {
      _showSnackBar('The kitchen already has everything on this order.');
      return;
    }

    if (!_revalidateTableCoupon(cartState)) return;

    if (!await RegisterClosedDialog.checkOfflineRegisterFromSqlite(context)) {
      return;
    }
    if (!mounted) return;

    final modErr = _findDineInCartModifierError();
    if (modErr != null) {
      _showSnackBar(modErr, isError: true);
      return;
    }

    // Open Kitchen In popup immediately with a loader; run single unified
    // sync-status, cash register, and tracked-stock check inside the popup
    // (zero pre-popup API delay and zero duplicate sync-status calls).
    final initialOrderNum = cartState.activeOrderNumber ?? 'ORD-DINEIN';
    final initialTotal = _grandTotal;
    final itemCount = _currentCart.fold(0, (sum, i) => sum + i.quantity);

    await showKitchenInDialog(
      context: context,
      tableName: table.tableName,
      floorName: table.floorName,
      initialOrderNum: initialOrderNum,
      initialTotal: initialTotal,
      itemCount: itemCount,
      onSendToKitchen: () async {
        await runPreOrderChecksInPopup(
          actionTitle: 'Kitchen In',
          lines: _currentCart.map(
            (i) => (
              product: i.product,
              variation: i.selectedVariation,
              quantity: i.quantity,
            ),
          ),
          excludeOrderId: cartState.activeOrderId,
          existingSentByScopeKey: cartState.committedScopeQty,
        );

        // Capture items being reduced/voided in this Kitchen In submission
        final List<_DineInVoidItem> deltaVoids = [];
        for (final entry in cartState.kitchenSent.entries) {
          final sentQty = entry.value;
          final currentQty = cartState.kitchenCurrent[entry.key] ?? 0;
          final diff = sentQty - currentQty;
          if (diff > 0) {
            final prevItem = cartState.items.cast<_DineInCartItem?>().firstWhere(
                  (i) => i?.kitchenKey == entry.key,
                  orElse: () => null,
                );
            if (prevItem != null) {
              deltaVoids.add(
                _DineInVoidItem(
                  productId: prevItem.product.id,
                  productName: prevItem.product.name,
                  price: prevItem.unitPrice,
                  quantity: diff,
                  modifierNames: prevItem.modifierEntries.isNotEmpty
                      ? prevItem.modifierEntries.map((m) => m.formattedLabel).toList()
                      : prevItem.selectedModifiers.map((m) => m.name).toList(),
                  comboItemNames: prevItem.comboSelections.isNotEmpty
                      ? prevItem.comboSelections.expand((c) => [
                          c.includedProduct.name,
                          ...c.selectedModifiers.map((m) => '  • ${m.formattedLabel}'),
                        ]).toList()
                      : prevItem.product.comboItems.map((c) => c.name).toList(),
                ),
              );
            } else {
              final parts = entry.key.split('|');
              final pId = parts.isNotEmpty ? int.tryParse(parts[0]) : null;
              final pName = parts.length > 1 ? parts[1] : 'Item';
              final pPrice = parts.length > 2 ? double.tryParse(parts[2]) ?? 0.0 : 0.0;
              deltaVoids.add(
                _DineInVoidItem(
                  productId: pId,
                  productName: pName,
                  price: pPrice,
                  quantity: diff,
                ),
              );
            }
          }
        }

        final itemsPayload = _currentCart.map((i) => i.toOrderItem()).toList();
        _kitchenInInFlightTableId = table.id;
        Map<String, dynamic> res;
        try {
          res = await OrderService.instance.placeOrder(
            items: itemsPayload,
            subtotal: _subtotal,
            discountType: cartState.discountType,
            discountValue: cartState.discountValue,
            discountAmount: _discountAmount,
            taxPercentage: _pricing.taxPercentage,
            taxAmount: _taxAmount,
            taxGroupId: _pricing.taxGroupId,
            taxGroupName: _pricing.taxGroupName,
            taxBreakdown: _pricing.taxBreakdown,
            itemTaxBreakdowns: _pricing.itemTaxBreakdowns,
            productBasedTaxEnabled: _productBasedTaxEnabled,
            grandTotal: _grandTotal,
            orderStatus: OrderService.statusKitchenIn,
            orderType: OrderService.typeDineIn,
            floorId: table.floorId,
            floorName: table.floorName,
            tableId: table.id,
            tableName: table.tableName,
            pax: cartState.pax ?? 1,
            customerId: cartState.customerId,
            customerName: cartState.customerName,
            customerPhone: cartState.customerPhone,
            couponId: cartState.appliedCoupons.isNotEmpty &&
                    cartState.appliedCoupons.first.id > 0
                ? cartState.appliedCoupons.first.id
                : null,
            couponCode: cartState.appliedCoupons.isNotEmpty
                ? cartState.appliedCoupons.first.couponCode
                : null,
            coupons:
                cartState.appliedCoupons.isNotEmpty ? cartState.appliedCoupons : null,
            expectedOrderId: cartState.expectedOrderId,
            expectedRevisionNumber: cartState.expectedRevisionNumber,
          );
        } finally {
          if (_kitchenInInFlightTableId == table.id) {
            _kitchenInInFlightTableId = null;
          }
        }

        if (res['success'] == true) {
          cartState.serverHadCoupon = cartState.appliedCoupons.isNotEmpty;
          cartState.hasPriceEdits = false;
          final savedTotal = res['grand_total'] != null
              ? AppConstants.parseDouble(res['grand_total'])
              : _grandTotal;
          cartState.activeOrderId = res['order_id'] as int?;
          cartState.expectedOrderId = cartState.activeOrderId;
          cartState.expectedRevisionNumber = AppConstants.parseInt(
            res['revision_number'],
            cartState.expectedRevisionNumber + 1,
          );
          cartState.remoteConflictOrder = null;
          cartState.remoteConflictMessage = null;
          final orderNum = res['order_number'] as String? ?? initialOrderNum;
          cartState.activeOrderNumber = res['order_number'] as String?;

          final orderId = AppConstants.parseInt(res['order_id']);
          KitchenDeltaResult? printResult;
          if (orderId != 0) {
            printResult = await ReceiptService.printKitchenDelta(
              order: {'id': orderId, 'order_number': cartState.activeOrderNumber},
            );

            // Accumulate voided items in cartState.voidedItems
            final voidToAdd = printResult.voidItems.isNotEmpty
                ? printResult.voidItems.map((vl) => _DineInVoidItem(
                      productId: vl.productId,
                      productName: vl.productName,
                      price: vl.price,
                      quantity: vl.quantity,
                    )).toList()
                : deltaVoids;

            for (final dv in voidToAdd) {
              final existing = cartState.voidedItems.cast<_DineInVoidItem?>().firstWhere(
                    (v) => (v?.productId != null && v?.productId == dv.productId) || v?.productName == dv.productName,
                    orElse: () => null,
                  );
              if (existing != null) {
                existing.quantity += dv.quantity;
              } else {
                cartState.voidedItems.add(dv);
              }
            }

            await _refreshKitchenSent(table.id, orderId);
            final committed = <String, int>{};
            for (final item in cartState.items) {
              final k = StockRecord.scopeKey(
                item.product.id,
                variationId: item.selectedVariation?.id,
              );
              committed[k] = (committed[k] ?? 0) + item.quantity;
            }
            cartState.committedScopeQty = committed;

            final seenKeys = <String>{};
            final cachedKitchenSent = <Map<String, dynamic>>[];
            for (final item in cartState.items) {
              final sentQty = cartState.kitchenSent[item.kitchenKey] ?? 0;
              if (sentQty > 0 && seenKeys.add(item.kitchenKey)) {
                cachedKitchenSent.add({
                  'product_id': item.product.id,
                  'product_name': item.formattedName,
                  'price': item.unitPrice,
                  'quantity': sentQty,
                });
              }
            }
            await OrderSqlite.instance.updateOrderKitchenState(
              orderId,
              kitchenSentItems: cachedKitchenSent,
              voidItems: cartState.voidedItems.map((v) => v.toJson()).toList(),
            );
          }

          if (orderId != 0) {
            await FloorPlanState.instance.onTableOrderPlaced(
              tableId: table.id,
              orderId: orderId,
              orderNumber: cartState.activeOrderNumber ?? '',
            );
          } else {
            if (_selectedFloor != null) _loadTablesForFloor(_selectedFloor!.id);
          }

          if (printResult != null &&
              !printResult.printed &&
              !printResult.skipped &&
              printResult.hadWork) {
            _showSnackBar(
              'Order saved, but the kitchen ticket did not print. '
              'Kitchen In is still pending — press it again.',
              isError: true,
            );
          }

          return {
            'success': true,
            'order_number': orderNum,
            'grand_total': savedTotal,
          };
        } else {
          final syncEx = ProductSyncRequiredException.tryFromResponseMap(res);
          if (syncEx != null) {
            throw syncEx;
          }
          if (isOutOfStockErrorResult(res)) {
            return {
              'success': false,
              'isStandardError': false,
              'message': buildOutOfStockErrorMessage(res),
            };
          }
          if (res['code'] == 'ORDER_CONFLICT') {
            final conflictOrder = res['current_order'] is Map
                ? Map<String, dynamic>.from(res['current_order'] as Map)
                : null;
            final conflictOrdId = AppConstants.parseInt(conflictOrder?['id']);
            final isSameSharedOrder = cartState.activeOrderId != null &&
                cartState.activeOrderId! > 0 &&
                conflictOrdId == cartState.activeOrderId;
            final orderNum = conflictOrder?['order_number']?.toString() ??
                cartState.activeOrderNumber ??
                '';
            final tableLabel = _formatTableLabel(table.tableName);
            final conflictMsg = isSameSharedOrder
                ? '$tableLabel order${orderNum.isNotEmpty ? ' #$orderNum' : ''} was updated by another terminal.'
                : (res['message']?.toString() ??
                    '$tableLabel was updated by another terminal.');
            if (mounted) {
              setState(() {
                cartState.remoteConflictOrder = conflictOrder;
                cartState.remoteConflictMessage = conflictMsg;
              });
            }
            return {
              'success': false,
              'isStandardError': false,
              'message':
                  '$conflictMsg Use "View Existing" or "Add My Items" in the cart banner.',
            };
          }
          return {
            'success': false,
            'isStandardError': true,
            'message': ApiErrorHelper.standardErrorMessage,
          };
        }
      },
      onFinish: () {
        _closeCart();
      },
    );
  }

  // ── COMPLETE ORDER ────────────────────────────────────────────

  /// Snapshots the current table's cart into printable receipt lines.
  ///
  /// Combo components and modifiers are named exactly as they are stored in
  /// `product_name`, so a receipt reprinted later from Sales History matches
  /// the one printed at completion time.
  List<ReceiptItem> _buildReceiptItems() {
    final out = <ReceiptItem>[];
    final cart = _currentCart;
    for (var idx = 0; idx < cart.length; idx++) {
      final i = cart[idx];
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

  Future<void> _handleCompleteOrder() async {
    if (_cartTable == null) return;
    if (_currentCart.isEmpty) {
      _showSnackBar('Cart is empty. Add items first.', isError: true);
      return;
    }

    final table = _cartTable!;
    final cartState = _stateFor(table.id);
    if (!_revalidateTableCoupon(cartState)) return;

    if (!await RegisterClosedDialog.checkOfflineRegisterFromSqlite(context)) {
      return;
    }
    if (!mounted) return;

    final modErr = _findDineInCartModifierError();
    if (modErr != null) {
      _showSnackBar(modErr, isError: true);
      return;
    }

    // Open Select Payment Type popup immediately with a loader; run single
    // unified sync-status, cash register, and tracked-stock check inside the
    // popup (zero pre-popup API delay and zero duplicate sync-status calls).
    final paymentSelection = await showPaymentMethodSelectionDialog(
      context,
      orderNumber: cartState.activeOrderNumber,
      subtitle: 'Dine-In · ${table.tableName}',
      grandTotal: _grandTotal,
      customerId: cartState.customerId,
      customerName: cartState.customerName,
      customerCredits: cartState.customerCredits,
      customerPoints: cartState.customerPoints,
      preLoadCheck: () => runPreOrderChecksInPopup(
        actionTitle: 'Complete Order',
        lines: _currentCart.map(
          (i) => (
            product: i.product,
            variation: i.selectedVariation,
            quantity: i.quantity,
          ),
        ),
        excludeOrderId: cartState.activeOrderId,
        existingSentByScopeKey: cartState.committedScopeQty,
      ),
    );
    if (paymentSelection == null || !mounted) return;
    final selectedPaymentMethod = paymentSelection.paymentMethod;
    final splitPayments = paymentSelection.splitPayments;

    // Subterminal cash gating check before checkout
    if (!RegisterClosedDialog.checkCanTransact(
      context: context,
      paymentMethod: selectedPaymentMethod,
    )) {
      return;
    }

    // 3. Immediately display the existing Receipt popup with its exact height and width.
    // Initially, show only the loader inside the popup.
    // Do not wait for the receipt API response before displaying the popup.
    final receiptDone = await showReceiptPreview(
      context: context,
      forceShowPreview: true,
      loadReceipt: () async {
        if (cartState.activeOrderId == null || cartState.activeOrderId! <= 0) {
          final activeRes = await OrderService.instance.getActiveOrderForTableResult(
            table.id,
          );
          if (activeRes['success'] != true) {
            throw Exception(
              activeRes['message'] ?? ApiErrorHelper.internetUnavailableMessage,
            );
          }
          final active = activeRes['order'] is Map
              ? Map<String, dynamic>.from(activeRes['order'] as Map)
              : null;
          if (active != null) {
            cartState.activeOrderId = AppConstants.parseInt(active['id']);
            cartState.activeOrderNumber = active['order_number'] as String?;
            cartState.kitchenSent = kitchenSentFromOrder(active);
            final committed = <String, int>{};
            final activeItems = active['items'] as List? ?? const [];
            for (final raw in activeItems) {
              if (raw is! Map) continue;
              final pid = AppConstants.parseInt(raw['product_id']);
              if (pid <= 0) continue;
              final vid = AppConstants.parseInt(raw['variation_id']);
              final qty = AppConstants.parseInt(raw['quantity'], 1);
              final k = StockRecord.scopeKey(pid, variationId: vid > 0 ? vid : null);
              committed[k] = (committed[k] ?? 0) + (qty < 1 ? 1 : qty);
            }
            cartState.committedScopeQty = committed;
            cartState.serverHadCoupon =
                active['applied_coupon_id'] != null ||
                (active['applied_coupon_code']?.toString().trim().isNotEmpty ??
                    false);
          }
        }

        String orderNum = cartState.activeOrderNumber ?? 'ORD-DINEIN';
        final existingOrderId = cartState.activeOrderId;
        int orderId = existingOrderId ?? 0;

        // If the table was already sent to Kitchen In and has no pending unsent kitchen items or price edits:
        final alreadySentToKitchen = (existingOrderId != null && existingOrderId > 0) &&
            !cartState.hasPendingKitchenWork &&
            !cartState.hasPriceEdits;

        if (!alreadySentToKitchen) {
          // Direct checkout or table with newly added items: save changes.
          final saveRes = await OrderService.instance.placeOrder(
            items: _currentCart.map((i) => i.toOrderItem()).toList(),
            subtotal: _subtotal,
            discountType: cartState.discountType,
            discountValue: cartState.discountValue,
            discountAmount: _discountAmount,
            taxPercentage: _pricing.taxPercentage,
            taxAmount: _taxAmount,
            taxGroupId: _pricing.taxGroupId,
            taxGroupName: _pricing.taxGroupName,
            taxBreakdown: _pricing.taxBreakdown,
            itemTaxBreakdowns: _pricing.itemTaxBreakdowns,
            productBasedTaxEnabled: _productBasedTaxEnabled,
            grandTotal: _grandTotal,
            orderStatus: OrderService.statusKitchenIn,
            orderType: OrderService.typeDineIn,
            floorId: table.floorId,
            floorName: table.floorName,
            tableId: table.id,
            tableName: table.tableName,
            pax: cartState.pax ?? 1,
            customerId: cartState.customerId,
            customerName: cartState.customerName,
            customerPhone: cartState.customerPhone,
            paymentMethod: selectedPaymentMethod,
            splitPayments: splitPayments,
            couponId: cartState.appliedCoupons.isNotEmpty &&
                    cartState.appliedCoupons.first.id > 0
                ? cartState.appliedCoupons.first.id
                : null,
            couponCode: cartState.appliedCoupons.isNotEmpty
                ? cartState.appliedCoupons.first.couponCode
                : null,
            coupons:
                cartState.appliedCoupons.isNotEmpty ? cartState.appliedCoupons : null,
          );

          if (saveRes['success'] != true) {
            final syncEx = ProductSyncRequiredException.tryFromResponseMap(saveRes);
            if (syncEx != null) throw syncEx;
            if (isOutOfStockErrorResult(saveRes)) {
              throw Exception(buildOutOfStockErrorMessage(saveRes));
            }
            throw Exception(
              saveRes['message'] ?? ApiErrorHelper.standardErrorMessage,
            );
          }

          cartState.serverHadCoupon = cartState.appliedCoupons.isNotEmpty;
          cartState.hasPriceEdits = false;
          orderId = AppConstants.parseInt(saveRes['order_id']);
          cartState.activeOrderId = orderId != 0 ? orderId : cartState.activeOrderId;
          orderNum = saveRes['order_number'] as String? ??
              cartState.activeOrderNumber ??
              orderNum;
          cartState.activeOrderNumber = orderNum;
          final committed = <String, int>{};
          for (final item in cartState.items) {
            final k = StockRecord.scopeKey(
              item.product.id,
              variationId: item.selectedVariation?.id,
            );
            committed[k] = (committed[k] ?? 0) + item.quantity;
          }
          cartState.committedScopeQty = committed;
        }

        final finalOrderId = cartState.activeOrderId ?? orderId;
        if (finalOrderId != 0) {
          ReceiptAutoPrint.instance.markAsPrinted(finalOrderId);
        }

        // Display preview immediately with cached business name & points while
        // full settings/points/business reads, kitchen delta batch (claim ->
        // fetchFullOrder -> print -> settle), and customer thermal printing
        // execute independently in the background.
        final cachedBusinessName =
            PostPaymentReceiptCoordinator.resolveCachedBusinessName();
        final cachedPointsValue = SettingsService.instance.cachedPointsValue;
        final cachedMinOrderAmount =
            SettingsService.instance.cachedPointsMinOrderAmount;
        final cachedRedeemAmount =
            SettingsService.instance.cachedPointsRedeemAmount;
        final splitSnapshot = splitPayments
            ?.map((e) => Map<String, dynamic>.from(e))
            .toList(growable: false);

        final pricingRo = _pricing.roundOffAmount;
        final finalRo = _pricing.hasRoundOff ? pricingRo : 0.0;
        final finalOrigAmt = _pricing.hasRoundOff ? _pricing.originalAmount : null;
        final finalPayableAmt =
            _pricing.hasRoundOff ? _pricing.payableAmount : _grandTotal;
        final finalRoType = _pricing.hasRoundOff ? _roundOffType : null;

        final receiptCoupons = [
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
        final primaryDineCoupon = cartState.appliedCoupons.isNotEmpty
            ? cartState.appliedCoupons.first.coupon
            : null;
        final previewPointsEarned = SettingsService.calculateEarnedPoints(
          orderStatus: OrderService.statusCompleted,
          customerId: cartState.customerId,
          qualifyingAmount: finalPayableAmt,
          paymentMethod: selectedPaymentMethod,
          splitPayments: splitSnapshot,
          pointsValue: cachedPointsValue,
          minOrderAmount: cachedMinOrderAmount,
        );
        final previewPointsRedeemed = paymentSelection.pointsUsed ??
            ((splitSnapshot ?? const <Map<String, dynamic>>[]).fold<int>(
              0,
              (acc, sp) {
                final pm =
                    (sp['payment_method'] ?? sp['method'] ?? '').toString();
                if (!SettingsService.isPointsPaymentMethod(pm)) return acc;
                final explicitPts = AppConstants.parseInt(sp['points_used']);
                return acc +
                    (explicitPts > 0
                        ? explicitPts
                        : SettingsService.computePointsRequiredForCurrency(
                            AppConstants.parseDouble(sp['amount']),
                            redeemAmount: cachedRedeemAmount,
                          ));
              },
            ));
        final receiptOrder = ReceiptOrder(
          orderNumber: orderNum,
          status: OrderService.statusCompleted,
          subtotal: _subtotal,
          discount: _discountAmount,
          taxAmount: _taxAmount,
          taxPercentage: _pricing.taxPercentage,
          taxBreakdown: _pricing.taxBreakdown,
          total: _grandTotal,
          originalAmount: finalOrigAmt,
          roundOffAmount: finalRo,
          payableAmount: finalPayableAmt,
          roundOffType: finalRoType,
          createdAt: DateTime.now(),
          orderType: OrderService.typeDineIn,
          tableName: table.tableName,
          pax: cartState.pax ?? 1,
          customerName: cartState.customerName,
          customerPhone: cartState.customerPhone,
          paymentMethod: selectedPaymentMethod,
          splitPayments: splitSnapshot,
          pointsEarned: previewPointsEarned,
          pointsRedeemed: previewPointsRedeemed,
          couponName: receiptCoupons.isNotEmpty
              ? receiptCoupons.map((c) => c.couponName).join(', ')
              : primaryDineCoupon?.couponName,
          couponCode: primaryDineCoupon?.couponCode,
          couponType: primaryDineCoupon?.couponType,
          couponDiscount: _couponDiscountAmount,
          couponDeductionMode: _pricing.deductionMode,
          coupons: receiptCoupons,
          couponBeforeGstDiscountOverride: _pricing.beforeGstCouponDiscount,
          couponAfterGstDiscountOverride: _pricing.afterGstCouponDiscount,
        );
        final receiptItems = _buildReceiptItems();

        final postPaymentJob =
            PostPaymentReceiptCoordinator.instance.startDineInPostPayment(
          order: receiptOrder,
          items: receiptItems,
          orderId: orderId,
          orderNumber: orderNum,
          shouldPrintKitchenDelta: !alreadySentToKitchen && orderId != 0,
          pointsInputs: DineInPointsPreviewInputs(
            customerId: cartState.customerId,
            qualifyingAmount: finalPayableAmt,
            paymentMethod: selectedPaymentMethod,
            splitPayments: splitSnapshot,
            explicitPointsUsed: paymentSelection.pointsUsed,
          ),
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

    // 4. Dine-In – Order Completed Popup
    // When the user clicks Done in the Receipt popup:
    // Immediately display the existing Order Completed popup.
    // Maintain its exact existing height and width.
    // Initially, show only a loader while the completion API request is processing.
    // Once the response is received successfully, display the order completion details.
    final finalOrderId = cartState.activeOrderId ?? 0;
    final orderNum = cartState.activeOrderNumber ?? 'ORD-DINEIN';
    final currentFloorName = table.floorName;
    final currentTableName = table.tableName;
    final currentPaidTotal = _grandTotal;

    await showOrderCompletedDialog(
      context: context,
      orderNum: orderNum,
      tableName: currentTableName,
      floorName: currentFloorName,
      selectedPaymentMethod: selectedPaymentMethod,
      initialPaidTotal: currentPaidTotal,
      onCompleteOrder: () async {
        final res = await OrderService.instance.updateOrderStatus(
          finalOrderId,
          OrderService.statusCompleted,
          paymentMethod: selectedPaymentMethod,
          splitPayments: splitPayments,
          pax: cartState.pax ?? 1,
          discountType: cartState.discountType,
          discountValue: cartState.discountValue,
          subtotal: _subtotal,
          discountAmount: _discountAmount,
          taxPercentage: _pricing.taxPercentage,
          taxAmount: _taxAmount,
          taxGroupId: _pricing.taxGroupId,
          taxGroupName: _pricing.taxGroupName,
          taxBreakdown: _pricing.taxBreakdown,
          itemTaxBreakdowns: _pricing.itemTaxBreakdowns,
          grandTotal: _grandTotal,
          productBasedTaxEnabled: _productBasedTaxEnabled ||
              _currentCart.any(
                (i) => i.historicalTaxSnapshot?.productTaxEnabled == true,
              ),
          couponId: cartState.appliedCoupons.isNotEmpty &&
                  cartState.appliedCoupons.first.id > 0
              ? cartState.appliedCoupons.first.id
              : null,
          couponCode: cartState.appliedCoupons.isNotEmpty
              ? cartState.appliedCoupons.first.couponCode
              : null,
          coupons: cartState.appliedCoupons.isNotEmpty
              ? cartState.appliedCoupons
              : (cartState.serverHadCoupon ? const [] : null),
          removeCoupon:
              cartState.appliedCoupons.isEmpty && cartState.serverHadCoupon,
          customerId: cartState.customerId,
          customerName: cartState.customerName,
          customerPhone: cartState.customerPhone,
        );

        if (res['success'] == true) {
          if (finalOrderId != 0) {
            ReceiptAutoPrint.instance.markAsPrinted(finalOrderId);
          }
          // Mark the table as Completed (Red "Paid") immediately in shared state + SQLite
          // until staff explicitly click Close Table.
          await FloorTableService.instance.updateTableStatus(table.id, 'Completed');
          await FloorPlanState.instance.onTablePaymentCompleted(tableId: table.id);
          // Clear temporary cart state for this table
          _cartState = _TableCartState();
        }

        return res;
      },
      onFinish: () {
        _closeCart();
      },
    );
  }

  // ── FILTERED PRODUCTS ────────────────────────────────────────

  /// Filtered against the shared catalogue's in-memory index — local, never a
  /// request, and shared with Quick Sale so both grids agree on what a search
  /// matches.
  List<ProductModel> get _filteredProducts => _catalog.filter(
    categoryName: _selectedCategoryName,
    query: _searchQuery,
  );

  // ══════════════════════════════════════════════════
  //  BUILD
  // ══════════════════════════════════════════════════

  /// No top bar in either view: table selection opens on the Floor card, and
  /// an open table opens straight onto the menu section. The table's identity
  /// lives in the cart panel, which also carries the way back.
  @override
  Widget build(BuildContext context) {
    // The catalogue only blocks the screen when there is genuinely nothing to
    // show. A Refresh running over an existing menu leaves the tables and the
    // product grid up, with progress shown in the header button.
    if (_isLoading || _catalog.isInitialLoading) {
      return Container(
        color: AppConstants.posBackground,
        child: const Center(
          child: CircularProgressIndicator(color: AppConstants.posGreen),
        ),
      );
    }

    return _cartTable != null
        ? _buildCartView() // Table cart opened
        : _buildTableGrid(); // Floor/table selection view
  }

  // ══════════════════════════════════════════════════
  //  SEARCH BAR — category dropdown + product search
  // ══════════════════════════════════════════════════

  /// Sits at the top of the ordering view: the category popup trigger on the
  /// left, the product search filling the rest.
  Widget _buildSearchBar() {
    return ProductSearchBar(
      categories: _categories,
      selectedCategory: _selectedCategoryName,
      productCounts: _categoryCounts,
      onCategorySelected: (name) =>
          setState(() => _selectedCategoryName = name),
      controller: _searchCtrl,
      query: _searchQuery,
      onQueryChanged: (v) => setState(() => _searchQuery = v),
    );
  }

  /// Product count per category name, for the category cards and popup.
  /// Precomputed by the catalogue rather than recounted here on every frame.
  Map<String, int> get _categoryCounts => _catalog.categoryCounts;

  // ══════════════════════════════════════════════════
  //  FLOOR CHIPS — table selection view only
  // ══════════════════════════════════════════════════

  /// Horizontally scrollable floor chips, used by [_buildFloorCard].
  ///
  /// This is the only floor control in the screen: once a table is open the
  /// menu view has none, and the order takes its floor from the table.
  Widget _buildFloorChips() {
    return ListView.builder(
      scrollDirection: Axis.horizontal,
      itemCount: _floors.length,
      itemBuilder: (_, i) {
        final floor = _floors[i];
        final isSelected = _selectedFloor?.id == floor.id;

        return GestureDetector(
          onTap: () {
            setState(() {
              _selectedFloor = floor;
              // Floor-switch is free: tables live in FloorPlanState, already indexed.
              _tables = FloorPlanState.instance.tablesForFloor(floor.id);
            });
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            margin: const EdgeInsets.only(right: 8),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: isSelected
                  ? AppConstants.posGreen
                  : const Color(0xFFF3F4F6),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isSelected
                    ? AppConstants.posGreen
                    : AppConstants.posBorderMedium,
              ),
              boxShadow: isSelected
                  ? [
                      BoxShadow(
                        color: AppConstants.posGreen.withValues(alpha: 0.3),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ]
                  : [],
            ),
            child: Text(
              floor.name,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? Colors.white : AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        );
      },
    );
  }

  /// Shared surface styling for the Floor and Tables cards.
  BoxDecoration get _sectionCardDecoration => BoxDecoration(
    color: AppConstants.posSurface,
    borderRadius: BorderRadius.circular(16),
    border: Border.all(color: AppConstants.posBorderMedium),
    boxShadow: [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.04),
        blurRadius: 10,
        offset: const Offset(0, 2),
      ),
    ],
  );

  /// Card header: coloured icon tile, title, subtitle and an optional trailing
  /// widget. Used by both section cards so they line up visually.
  Widget _cardHeader({
    required IconData icon,
    required Color iconColor,
    required Color iconBackground,
    required String title,
    required String subtitle,
    Widget? trailing,
  }) {
    return Row(
      children: [
        Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            color: iconBackground,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 20, color: iconColor),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 12), trailing],
      ],
    );
  }

  // ══════════════════════════════════════════════════
  //  TABLE GRID VIEW
  // ══════════════════════════════════════════════════

  Widget _buildTableGrid() {
    return Container(
      color: AppConstants.posBackground,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildFloorCard(),
          const SizedBox(height: 16),
          Expanded(
            child: _selectedFloor == null
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.domain_disabled_rounded,
                          size: 48,
                          color: AppConstants.posTextLight,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'No floors available',
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Tap the Refresh button above to load floors from server.',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppConstants.posTextLight,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  )
                : _isFloorPlanView
                    ? _buildFloorPlanCanvasCard()
                    : _buildTablesCard(),
          ),
        ],
      ),
    );
  }

  // ── Floor card: title + floor options ────────────────────────

  Widget _buildFloorCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: _sectionCardDecoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardHeader(
            icon: Icons.domain_rounded,
            iconColor: AppConstants.posGreen,
            iconBackground: AppConstants.posGreenLight,
            title: 'Floor',
            subtitle: 'Choose a floor to view its tables',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_floors.isNotEmpty) ...[
                  // Floor Plan toggle button
                  InkWell(
                    onTap: () async {
                      if (!mounted) return;
                      final next = !_isFloorPlanView;
                      setState(() {
                        _isFloorPlanView = next;
                      });
                      await SettingsService.instance.setDineInTableView(
                        next ? SettingsService.kDineInViewFloorPlan : SettingsService.kDineInViewGrid,
                      );
                    },
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: _isFloorPlanView ? AppConstants.posGreen : Colors.white,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: _isFloorPlanView ? AppConstants.posGreen : AppConstants.posBorderMedium,
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _isFloorPlanView ? Icons.grid_view_rounded : Icons.architecture_rounded,
                            size: 15,
                            color: _isFloorPlanView ? Colors.white : AppConstants.posTextDark,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _isFloorPlanView ? 'Table Grid' : 'Floor Plan',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: _isFloorPlanView ? Colors.white : AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppConstants.posGreenBorder),
                    ),
                    child: Text(
                      '${_floors.length} ${_floors.length == 1 ? 'Floor' : 'Floors'}',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posGreenDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                _FloorRefreshButton(
                  onRefresh: _handleRefreshFloorPlan,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          if (_floors.isEmpty)
            Text(
              'No floors configured',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppConstants.posTextLight,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            )
          else
            SizedBox(height: 36, child: _buildFloorChips()),
        ],
      ),
    );
  }

  // ── Tables card: full-width table layout for the selected floor ──

  Widget _buildTablesCard() {
    final availableCount = _tables.where((t) => t.isAvailable).length;
    final reservedCount = _tables.where((t) => t.isReserved).length;
    final paidCount = _tables.where((t) => t.isPaymentCompleted).length;

    return Container(
      width: double.infinity,
      decoration: _sectionCardDecoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Card header + status legend
          Container(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppConstants.posBorder)),
            ),
            child: _cardHeader(
              icon: Icons.table_restaurant_rounded,
              iconColor: const Color(0xFFF97316),
              iconBackground: const Color(0xFFFFF7ED),
              title: 'Tables — ${_selectedFloor!.name}',
              subtitle:
                  '${_tables.length} tables  •  $availableCount available${reservedCount > 0 ? '  •  $reservedCount reserved' : ''}${paidCount > 0 ? '  •  $paidCount paid' : ''}',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _legendDot(const Color(0xFF10B981), 'Available'),
                  const SizedBox(width: 14),
                  _legendDot(const Color(0xFF2563EB), 'Reserved'),
                  const SizedBox(width: 14),
                  _legendDot(const Color(0xFFF97316), 'Occupied'),
                  const SizedBox(width: 14),
                  _legendDot(const Color(0xFFEF4444), 'Paid'),
                ],
              ),
            ),
          ),

          // Table cards grid
          Expanded(
            child: _tables.isEmpty
                ? Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.table_bar_rounded,
                          size: 48,
                          color: Color(0xFF9CA3AF),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'No tables on this floor',
                          style: GoogleFonts.inter(
                            color: AppConstants.posTextLight,
                            fontSize: 14,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  )
                : LayoutBuilder(
                    builder: (_, constraints) {
                      // Keep the cards readable: fewer columns on narrow
                      // screens (phones) than on a wide POS terminal.
                      final width = constraints.maxWidth;
                      final crossAxisCount = width >= 1100
                          ? 6
                          : width >= 880
                          ? 5
                          : width >= 640
                          ? 4
                          : width >= 420
                          ? 3
                          : 2;

                      return GridView.builder(
                        padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: crossAxisCount,
                          childAspectRatio: 1.3,
                          crossAxisSpacing: 14,
                          mainAxisSpacing: 14,
                        ),
                        itemCount: _tables.length,
                        itemBuilder: (_, i) => _buildTableCard(_tables[i]),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  // ── Floor Plan canvas: visual representation of the restaurant layout ──

  Widget _buildFloorPlanCanvasCard() {
    final floor = _selectedFloor!;
    final availableCount = _tables.where((t) => t.isAvailable).length;
    final occupiedCount = _tables.where((t) => t.hasActiveOrder).length;
    final reservedCount = _tables.where((t) => t.isReserved).length;
    final paidCount = _tables.where((t) => t.isPaymentCompleted).length;

    final double canvasWidth =
        floor.canvasWidth > 0 ? floor.canvasWidth.toDouble() : 1200.0;

    // Resolve table geometry once (including fallback grid when coords are 0,0)
    // so both bounds calculation and rendering stay perfectly aligned.
    final bool allAtZero = _tables.length > 1 &&
        _tables.every((t) => t.positionX == 0.0 && t.positionY == 0.0);
    final resolvedTables = <_ResolvedFloorTable>[];
    double maxTableRight = 0.0;
    double maxTableBottom = 0.0;
    for (var i = 0; i < _tables.length; i++) {
      final table = _tables[i];
      final bool isRect = table.shape.toLowerCase() == 'rectangle';
      final double w =
          table.width > 0 ? table.width : (isRect ? 140.0 : 100.0);
      final double h =
          table.height > 0 ? table.height : (isRect ? 90.0 : 100.0);
      double left = table.positionX;
      double top = table.positionY;
      if (allAtZero || (left == 0.0 && top == 0.0 && i > 0)) {
        final col = i % 5;
        final row = i ~/ 5;
        left = 40.0 + col * (w + 30.0);
        top = 40.0 + row * (h + 30.0);
      }
      resolvedTables.add(
        _ResolvedFloorTable(
          table: table,
          left: left,
          top: top,
          width: w,
          height: h,
        ),
      );
      maxTableRight = math.max(maxTableRight, left + w);
      maxTableBottom = math.max(maxTableBottom, top + h);
    }

    const double rightPadding = 24.0;
    const double bottomPadding = 40.0;
    final double logicalWidth = math.max(canvasWidth, maxTableRight + rightPadding);
    final double logicalHeight = math.max(maxTableBottom + bottomPadding, 1.0);

    return Container(
      width: double.infinity,
      decoration: _sectionCardDecoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header + Status Legend
          Container(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppConstants.posBorder)),
            ),
            child: LayoutBuilder(
              builder: (_, headerConstraints) {
                final titleBlock = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: AppConstants.posGreenLight,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.architecture_rounded,
                        size: 20,
                        color: AppConstants.posGreenDark,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Floor Plan — ${floor.name}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${_tables.length} tables  •  $availableCount available${occupiedCount > 0 ? '  •  $occupiedCount occupied' : ''}${reservedCount > 0 ? '  •  $reservedCount reserved' : ''}${paidCount > 0 ? '  •  $paidCount paid' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                  ],
                );

                final legendAndToggle = Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _legendDot(
                      const Color(0xFF10B981),
                      'Available ($availableCount)',
                    ),
                    _legendDot(
                      const Color(0xFF2563EB),
                      'Reserved ($reservedCount)',
                    ),
                    _legendDot(
                      const Color(0xFFF97316),
                      'Occupied ($occupiedCount)',
                    ),
                    _legendDot(
                      const Color(0xFFEF4444),
                      'Paid ($paidCount)',
                    ),
                    InkWell(
                      onTap: () async {
                        setState(() => _isFloorPlanView = false);
                        await SettingsService.instance.setDineInTableView(
                          SettingsService.kDineInViewGrid,
                        );
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: AppConstants.posBorderMedium,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.grid_view_rounded,
                              size: 14,
                              color: AppConstants.posTextDark,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              'Table Grid',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );

                if (headerConstraints.maxWidth < 760) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      titleBlock,
                      const SizedBox(height: 10),
                      legendAndToggle,
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: titleBlock),
                    const SizedBox(width: 14),
                    legendAndToggle,
                  ],
                );
              },
            ),
          ),

          // Canvas Workspace — Full-width proportional layout with vertical scroll
          // matching Floor Plan Editor Mode on both Windows and Android.
          Expanded(
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(16),
              ),
              child: Container(
                width: double.infinity,
                color: Colors.white,
                child: _tables.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.table_restaurant_outlined,
                              size: 48,
                              color: AppConstants.posTextLight,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'No tables on ${floor.name}',
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final double viewportWidth = constraints.maxWidth.isFinite &&
                                  constraints.maxWidth > 0
                              ? constraints.maxWidth
                              : logicalWidth;
                          final double viewportHeight = constraints.maxHeight.isFinite &&
                                  constraints.maxHeight > 0
                              ? constraints.maxHeight
                              : logicalHeight;

                          // Scale uniformly to fill the entire available width
                          // with no empty left/right margins on Windows or Android.
                          final double scale =
                              logicalWidth > 0 ? (viewportWidth / logicalWidth) : 1.0;
                          final double renderHeight = math.max(
                            viewportHeight,
                            logicalHeight * scale,
                          );

                          return Scrollbar(
                            controller: _floorPlanScrollCtrl,
                            thumbVisibility: true,
                            interactive: true,
                            child: SingleChildScrollView(
                              key: const Key('dine_in_floor_plan_vertical_scroll'),
                              controller: _floorPlanScrollCtrl,
                              scrollDirection: Axis.vertical,
                              child: Container(
                                key: const Key('dine_in_floor_plan_canvas'),
                                width: viewportWidth,
                                height: renderHeight,
                                color: Colors.white,
                                child: Stack(
                                  children: [
                                    // Proportional grid matching Floor Plan Mode
                                    Positioned.fill(
                                      child: CustomPaint(
                                        painter: _FloorPlanGridPainter(
                                          gridSize: math.max(4.0, 20.0 * scale),
                                        ),
                                      ),
                                    ),
                                    for (final r in resolvedTables)
                                      Positioned(
                                        key: ValueKey(
                                          'dine_in_fp_table_${r.table.id}',
                                        ),
                                        left: r.left * scale,
                                        top: r.top * scale,
                                        width: r.width * scale,
                                        height: r.height * scale,
                                        child: _buildFloorPlanTableWidget(
                                          r.table,
                                          scale: scale,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFloorPlanTableWidget(TableModel table, {double scale = 1.0}) {
    final bool isCircle = table.shape.toLowerCase() == 'circle';
    final isInKitchen = table.isInKitchen;
    final isPaid = table.isPaymentCompleted;
    final isReserved = table.isReserved;

    final Color statusColor = isInKitchen
        ? const Color(0xFFF97316)
        : (isPaid
            ? const Color(0xFFEF4444)
            : (isReserved ? const Color(0xFF2563EB) : const Color(0xFF10B981)));

    final Color statusBg = isInKitchen
        ? const Color(0xFFFFF7ED)
        : (isPaid
            ? const Color(0xFFFEF2F2)
            : (isReserved ? const Color(0xFFEFF6FF) : const Color(0xFFF0FDF4)));

    final Color pillBg = isInKitchen
        ? const Color(0xFFFFEDD5)
        : (isPaid
            ? const Color(0xFFFEE2E2)
            : (isReserved ? const Color(0xFFDBEAFE) : const Color(0xFFDCFCE7)));

    final Color pillFg = isInKitchen
        ? const Color(0xFFC2410C)
        : (isPaid
            ? const Color(0xFFB91C1C)
            : (isReserved ? const Color(0xFF1D4ED8) : const Color(0xFF15803D)));

    final String statusLabel = isInKitchen
        ? 'Occupied'
        : (isPaid ? 'Paid' : (isReserved ? 'Reserved' : 'Available'));

    final double radius = (12.0 * scale).clamp(6.0, 14.0);
    final double borderW = (2.0 * scale).clamp(1.2, 2.5);
    final double labelScale = scale > 1.0 ? math.min(scale, 1.25) : 1.0;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _handleTableTap(table),
        onLongPress: () => _showTableActionDialog(table),
        customBorder: isCircle
            ? const CircleBorder()
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(radius),
              ),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: EdgeInsets.symmetric(
            horizontal: (6.0 * scale).clamp(3.0, 10.0),
            vertical: (4.0 * scale).clamp(2.0, 8.0),
          ),
          decoration: BoxDecoration(
            color: statusBg,
            shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
            borderRadius: isCircle ? null : BorderRadius.circular(radius),
            border: Border.all(
              color: statusColor,
              width: borderW,
            ),
            boxShadow: [
              BoxShadow(
                color: statusColor.withValues(alpha: 0.14),
                blurRadius: (8.0 * scale).clamp(3.0, 10.0),
                offset: Offset(0, (3.0 * scale).clamp(1.0, 3.0)),
              ),
            ],
          ),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    table.tableName,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 13.5 * labelScale,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextDark,
                      height: 1.15,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  if (_openingTableId == table.id) ...[
                    const SizedBox(height: 4),
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: statusColor,
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 3),
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: 7 * labelScale,
                        vertical: 1.5 * labelScale,
                      ),
                      decoration: BoxDecoration(
                        color: pillBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        table.pax > 0 ? '$statusLabel • ${table.pax}' : statusLabel,
                        style: GoogleFonts.inter(
                          fontSize: 9.5 * labelScale,
                          fontWeight: FontWeight.w700,
                          color: pillFg,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTableCard(TableModel table) {
    final bool isInKitchen = table.isInKitchen;
    final bool isPaid = table.isPaymentCompleted;
    final bool isReserved = table.isReserved;

    final Color statusColor = isInKitchen
        ? const Color(0xFFF97316)
        : isPaid
            ? const Color(0xFFEF4444)
            : isReserved
                ? const Color(0xFF2563EB)
                : const Color(0xFF10B981);

    final Color statusBg = isInKitchen
        ? const Color(0xFFFFF7ED)
        : isPaid
            ? const Color(0xFFFEF2F2)
            : isReserved
                ? const Color(0xFFEFF6FF)
                : AppConstants.posGreenLight;

    final String statusLabel = isInKitchen
        ? 'Occupied'
        : isPaid
            ? 'Paid'
            : isReserved
                ? 'Reserved'
                : 'Available';

    final String actionLabel = isInKitchen
        ? 'View Order'
        : isPaid
            ? 'Close Table'
            : 'Open Table';
    final bool isOpening = _openingTableId == table.id;

    final hasCart =
        _cartTable?.id == table.id && _cartState.items.isNotEmpty;
    final cartCount = hasCart
        ? _cartState.items.fold<int>(0, (s, i) => s + i.quantity)
        : 0;

    return GestureDetector(
      onTap: () => _handleTableTap(table),
      onLongPress: () => _showTableActionDialog(table),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: statusColor,
            width: 2.0,
          ),
          boxShadow: [
            BoxShadow(
              color: statusColor.withValues(alpha: 0.12),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: statusColor,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        statusLabel,
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: statusColor,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                  const Spacer(),
                  Text(
                    table.tableName,
                    style: GoogleFonts.inter(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text(
                        'ID: #${table.id}',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppConstants.posTextLight,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      if (table.pax > 0) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '${table.pax} Pax',
                            style: GoogleFonts.inter(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const Spacer(),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    decoration: BoxDecoration(
                      color: statusBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Center(
                      child: isOpening
                          ? SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: statusColor,
                              ),
                            )
                          : Text(
                              actionLabel,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: statusColor,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                    ),
                  ),
                ],
              ),
            ),
            if (hasCart)
              Positioned(
                top: 8,
                right: 8,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: AppConstants.posGreen,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '$cartCount item${cartCount == 1 ? '' : 's'}',
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showTableActionDialog(TableModel table) {
    final bool isInKitchen = table.isInKitchen;
    final bool isPaid = table.isPaymentCompleted;
    final bool isReserved = table.isReserved;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
        ),
        titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
        contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        title: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: isInKitchen
                    ? const Color(0xFFFFF7ED)
                    : isPaid
                        ? const Color(0xFFFEF2F2)
                        : isReserved
                            ? const Color(0xFFEFF6FF)
                            : const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                isInKitchen
                    ? Icons.kitchen_rounded
                    : isPaid
                        ? Icons.check_circle_outline_rounded
                        : isReserved
                            ? Icons.bookmark_added_rounded
                            : Icons.table_restaurant_rounded,
                color: isInKitchen
                    ? const Color(0xFFF97316)
                    : isPaid
                        ? const Color(0xFFEF4444)
                        : isReserved
                            ? const Color(0xFF2563EB)
                            : const Color(0xFF10B981),
                size: 22,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    table.tableName,
                    style: GoogleFonts.inter(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  Text(
                    '${table.floorName ?? _selectedFloor?.name ?? 'Floor'}  •  ID #${table.id}',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppConstants.posTextLight,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Divider(height: 24, color: AppConstants.posBorder),

            // If table is in kitchen (Orange): cannot reserve, disabled gray button
            if (isInKitchen) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE5E7EB)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.block_rounded, color: Color(0xFF9CA3AF), size: 20),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Reserve Table',
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF9CA3AF),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Cannot reserve table with an active kitchen order.',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: const Color(0xFF9CA3AF),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (isPaid) ...[
              // If table is Paid (Red): show Close Table button
              InkWell(
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await _closePaidTable(table);
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.cleaning_services_rounded,
                          color: Color(0xFF10B981),
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Close Table',
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF047857),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Reset table to Available (Green) for the next guests.',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: const Color(0xFF059669),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.arrow_forward_ios_rounded,
                        size: 14,
                        color: Color(0xFF10B981),
                      ),
                    ],
                  ),
                ),
              ),
            ] else if (isReserved) ...[
              // If table is reserved (Blue): show Unreserve Table button
              InkWell(
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await _toggleTableReservation(table, 'Available');
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFA7F3D0)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.lock_open_rounded,
                          color: Color(0xFF10B981),
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Unreserve Table',
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF047857),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Make table Available for Dine-In & QR ordering.',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: const Color(0xFF059669),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.arrow_forward_ios_rounded,
                        size: 14,
                        color: Color(0xFF10B981),
                      ),
                    ],
                  ),
                ),
              ),
            ] else ...[
              // If table is available (Green): show Reserve Table button
              InkWell(
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await _toggleTableReservation(table, 'Reserved');
                },
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2563EB).withValues(alpha: 0.15),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.bookmark_add_rounded,
                          color: Color(0xFF2563EB),
                          size: 18,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Reserve Table',
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF1D4ED8),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Mark table as Reserved in Blue & block customer QR ordering.',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: const Color(0xFF3B82F6),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.arrow_forward_ios_rounded,
                        size: 14,
                        color: Color(0xFF2563EB),
                      ),
                    ],
                  ),
                ),
              ),
            ],

            const SizedBox(height: 12),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(
                'Cancel',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextLight,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleTableReservation(TableModel table, String newStatus) async {
    final res = await FloorTableService.instance.updateTableStatus(table.id, newStatus);
    if (!mounted) return;
    if (res['success'] == true) {
      if (_selectedFloor != null) {
        _loadTablesForFloor(_selectedFloor!.id);
      }
      _showSnackBar(
        newStatus == 'Reserved'
            ? 'Table ${table.tableName} is now marked as Reserved.'
            : 'Table ${table.tableName} is now Available.',
      );
    } else {
      _showSnackBar(
        res['message'] ?? 'Failed to update table status.',
        isError: true,
      );
    }
  }

  Widget _legendDot(Color color, String label) {
    return Row(
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(shape: BoxShape.circle, color: color),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════
  //  CART VIEW (Products + Cart Panel)
  // ══════════════════════════════════════════════════

  /// Search bar, then category cards, then the product grid — with the cart
  /// panel alongside.
  Future<void> _closePaidTable(TableModel table) async {
    final res = await FloorTableService.instance.updateTableStatus(table.id, 'Available');
    if (!mounted) return;
    if (res['success'] == true) {
      await FloorPlanState.instance.onTableReleased(tableId: table.id);
      if (_selectedFloor != null) {
        _loadTablesForFloor(_selectedFloor!.id);
      }
      if (_cartTable?.id == table.id) {
        _closeCart();
      }
      _showSnackBar('${table.tableName} is now Available.');
    } else {
      _showSnackBar(
        res['message'] ?? 'Failed to close table.',
        isError: true,
      );
    }
  }

  Widget _buildCloseTablePanel(TableModel table) {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(left: BorderSide(color: Color(0xFFFECACA))),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xFFFEF2F2),
              border: Border(bottom: BorderSide(color: Color(0xFFFECACA))),
            ),
            child: Row(
              children: [
                Tooltip(
                  message: 'Back to tables',
                  child: InkWell(
                    onTap: _closeCart,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFFCA5A5)),
                      ),
                      child: const Icon(
                        Icons.arrow_back_rounded,
                        size: 18,
                        color: Color(0xFFB91C1C),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        table.tableName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFFB91C1C),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        '${table.floorName ?? _selectedFloor?.name ?? ""}  •  ID: #${table.id}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: const Color(0xFF7F1D1D),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEE2E2),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: const Color(0xFFFCA5A5)),
                  ),
                  child: Text(
                    'Paid',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFFB91C1C),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFFEF4444), width: 2),
                      ),
                      child: const Icon(
                        Icons.check_circle_rounded,
                        size: 36,
                        color: Color(0xFFEF4444),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '${table.tableName} — Paid',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Payment for the previous order is complete.\nClear the table and press Close Table to make it Available again.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppConstants.posTextMedium,
                        height: 1.45,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 22),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton.icon(
                        key: ValueKey('close_table_btn_${table.id}'),
                        onPressed: () => _closePaidTable(table),
                        icon: const Icon(Icons.cleaning_services_rounded, size: 18, color: Colors.white),
                        label: Text(
                          'Close Table',
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppConstants.posGreen,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 0,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextButton(
                      onPressed: _closeCart,
                      child: Text(
                        'Back to Tables',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCartView() {
    final bool isPaidTable = _cartTable?.isPaymentCompleted == true;
    return Row(
      children: [
        // Menu section: 60% width (blocked while viewing a Paid table awaiting Close Table).
        Expanded(
          flex: 60,
          child: IgnorePointer(
            ignoring: isPaidTable,
            child: Opacity(
              opacity: isPaidTable ? 0.45 : 1.0,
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
          ),
        ),
        // Cart section: 40% width.
        Expanded(
          flex: 40,
          child: isPaidTable
              ? _buildCloseTablePanel(_cartTable!)
              : _buildCartPanel(),
        ),
      ],
    );
  }

  Widget _buildRemoteConflictBanner(
    TableModel table,
    _TableCartState cartState,
  ) {
    return Container(
      key: const Key('dine_in_order_conflict_banner'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: const BoxDecoration(
        color: Color(0xFFFFFBEB),
        border: Border(bottom: BorderSide(color: Color(0xFFFDE68A))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: Color(0xFFD97706),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  cartState.remoteConflictMessage!,
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF92400E),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('conflict_view_existing_btn'),
                  onPressed: () => _openTableCart(table, reopenIfClosed: true),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFF92400E),
                    side: const BorderSide(color: Color(0xFFF59E0B)),
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(
                    'View Existing',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton(
                  key: const Key('conflict_append_items_btn'),
                  onPressed: () =>
                      _appendLocalItemsToRemoteOrder(table, cartState),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD97706),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    visualDensity: VisualDensity.compact,
                  ),
                  child: Text(
                    'Add My Items',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Category cards ───────────────────────────────────────────

  Widget _buildCategorySection() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: CategoryCardsRow(
        categories: _categories,
        selected: _selectedCategoryName,
        productCounts: _categoryCounts,
        onSelected: (name) => setState(() => _selectedCategoryName = name),
      ),
    );
  }

  // ── Product Grid ─────────────────────────────────────────────

  /// Minimum tile width allowing up to 6 products per row on tablet screens.
  static const double _minTileWidthWithImages = 115;
  static const double _minTileWidthNoImages = 110;

  /// The configured column count, capped so tiles stay legible when the
  /// product area is narrow (small window, or the cart panel taking its share).
  int _effectiveColumns(double availableWidth) {
    final minWidth = _showProductImages ? _minTileWidthWithImages : _minTileWidthNoImages;
    final fits = ((availableWidth - 28) / minWidth).floor();
    return fits.clamp(1, _gridColumns);
  }

  Widget _buildProductGrid() {
    final products = _filteredProducts;
    if (products.isEmpty) {
      // An empty catalogue plus an error is a load that failed, not a shop with
      // nothing to sell — and the two send staff looking for different problems.
      final failed = _catalog.products.isEmpty && _catalog.lastError != null;

      return Center(
        child: Text(
          failed
              ? 'Could not load products.\nUse Refresh in the header to try again.'
              : 'No products found',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = _effectiveColumns(constraints.maxWidth);
        const double crossSpacing = 10.0;
        const double mainSpacing = 10.0;
        const double paddingTotal = 28.0;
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
          padding: const EdgeInsets.all(14),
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
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
    if (n.contains('juice') || n.contains('drink')) emoji = '🧃';
    if (n.contains('salad')) emoji = '🥗';
    if (n.contains('soup')) emoji = '🍜';
    if (n.contains('pasta')) emoji = '🍝';
    if (n.contains('taco')) emoji = '🌮';
    if (n.contains('sushi')) emoji = '🍱';
    return Center(child: Text(emoji, style: const TextStyle(fontSize: 34)));
  }

  // ══════════════════════════════════════════════════
  //  CART PANEL (matches Quick Sale cart design)
  // ══════════════════════════════════════════════════

  Widget _buildCartPanel() {
    if (_cartTable == null) return const SizedBox.shrink();

    final table = _cartTable!;
    final cartState = _stateFor(table.id);
    // Display the Print QR icon in Dine-In Table Cart only when Dynamic QR (0) is active
    // and hide it when Static QR (1) is enabled.
    final bool showDynamicCartPrintQr =
        (_qrOrderType == SettingsService.kQrOrderTypeDynamic) &&
        _showPrintQrInCart &&
        BusinessModuleService.instance.isSmartOrderingEnabled();

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(left: BorderSide(color: Color(0xFFF0F0F0))),
      ),
      child: Column(
        children: [
          // Table info header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFFECFDF5),
              border: Border(bottom: BorderSide(color: Color(0xFFD1FAE5))),
            ),
            child: Row(
              children: [
                // The menu section has no header, so the way back to table
                // selection lives here, beside the table it belongs to.
                Tooltip(
                  message: 'Back to tables',
                  child: InkWell(
                    onTap: _closeCart,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppConstants.posGreenBorder),
                      ),
                      child: const Icon(
                        Icons.arrow_back_rounded,
                        size: 18,
                        color: AppConstants.posGreenDark,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              table.tableName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: AppConstants.posGreen,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                          const SizedBox(width: 8),
                          InkWell(
                            onTap: () async {
                              final updatedPax = await showDialog<int>(
                                context: context,
                                builder: (_) => TablePaxSelectionDialog(
                                  tableName: table.tableName,
                                  floorName: table.floorName ?? _selectedFloor?.name,
                                  tablePax: table.pax,
                                  initialPax: cartState.pax ?? 1,
                                  isEditing: true,
                                ),
                              );
                              if (updatedPax != null && mounted) {
                                setState(() {
                                  cartState.pax = updatedPax;
                                });
                              }
                            },
                            borderRadius: BorderRadius.circular(6),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(color: AppConstants.posGreenBorder),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.people_outline, size: 13, color: AppConstants.posGreenDark),
                                  const SizedBox(width: 4),
                                  Text(
                                    '${cartState.pax ?? 1} Pax',
                                    style: GoogleFonts.inter(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppConstants.posGreenDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                  const SizedBox(width: 3),
                                  const Icon(Icons.edit_outlined, size: 11, color: AppConstants.posGreenDark),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        '${table.floorName ?? ""}  •  ID: #${table.id}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                if (showDynamicCartPrintQr)
                  Tooltip(
                    message: 'Print Smart Ordering QR Code',
                    child: InkWell(
                      onTap: () => _showTableQrDialog(table),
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
                if (cartState.isMovedToKitchenIn || (table.activeOrderId != null && table.activeOrderId! > 0)) ...[
                  if (showDynamicCartPrintQr) const SizedBox(width: 8),
                  InkWell(
                    onTap: () => _voidDineInOrder(table, cartState),
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFFFECACA)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.delete_sweep_rounded, size: 15, color: AppConstants.posRed),
                          const SizedBox(width: 4),
                          Text(
                            cartState.voidedItems.isNotEmpty
                                ? 'Void (${cartState.voidedItems.fold<int>(0, (s, i) => s + i.quantity)})'
                                : 'Void',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              color: AppConstants.posRed,
                              fontWeight: FontWeight.w700,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          if (cartState.remoteConflictMessage != null)
            _buildRemoteConflictBanner(table, cartState),

          // Cart items
          Expanded(
            child: _currentCart.isEmpty && cartState.voidedItems.isEmpty
                ? _buildEmptyCart()
                : ListView(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    children: [
                      for (var i = 0; i < _currentCart.length; i++) ...[
                        if (i > 0)
                          const Divider(height: 1, color: Color(0xFFF8F8F8)),
                        _buildCartItem(_currentCart[i]),
                      ],
                      if (cartState.voidedItems.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        _buildVoidedItemsSection(cartState),
                      ],
                    ],
                  ),
          ),

          // Totals + Buttons
          const Divider(height: 1, color: Color(0xFFF0F0F0)),
          Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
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
                          'Discount (${cartState.discountType == 'fixed' ? '₹' : ''}${cartState.discountValue.toStringAsFixed(1)}${cartState.discountType == 'percentage' ? '%' : ''})',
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
                          onTap: () => _openDiscountDialog(cartState),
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
                                    cartState.discountType != 'none'
                                        ? 'Discount: ${cartState.discountType == 'fixed' ? '₹' : ''}${cartState.discountValue.toStringAsFixed(1)}${cartState.discountType == 'percentage' ? '%' : ''}'
                                        : 'Add Discount',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (cartState.items.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: GestureDetector(
                            onTap: () => _openApplyCouponDialog(cartState),
                            child: Container(
                              height: 44,
                              padding: const EdgeInsets.symmetric(horizontal: 8),
                              decoration: BoxDecoration(
                                color: cartState.appliedCoupons.isNotEmpty
                                    ? AppConstants.posGreenLight
                                    : const Color(0xFFF3F4F6),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: cartState.appliedCoupons.isNotEmpty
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
                                      cartState.appliedCoupons.isNotEmpty
                                          ? (_totalAppliedCouponsQty(cartState) > 1
                                              ? 'Change Coupon (${_totalAppliedCouponsQty(cartState)})'
                                              : 'Change Coupon')
                                          : 'Apply Coupon',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: cartState.appliedCoupons.isNotEmpty
                                            ? AppConstants.posGreenDark
                                            : AppConstants.posTextDark,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
                    customerId: cartState.customerId,
                    customerName: cartState.customerName,
                    customerPhone: cartState.customerPhone,
                    customerCredits: cartState.customerCredits,
                    customerPoints: cartState.customerPoints,
                    onCustomerChanged: (result) {
                      setState(() {
                        if (result.isRemoved) {
                          cartState.customerId = null;
                          cartState.customerName = null;
                          cartState.customerPhone = null;
                          cartState.customerCredits = null;
                          cartState.customerPoints = null;
                        } else {
                          cartState.customerId = result.id;
                          cartState.customerName = result.name;
                          cartState.customerPhone = result.phone;
                          cartState.customerCredits = result.credits;
                          cartState.customerPoints = result.points;
                        }
                        cartState.hasLocalEdits = true;
                      });
                    },
                  ),
                  // Kitchen In + Complete Order buttons (hidden only when cart is empty).
                  // For Static QR Pay at Counter orders, hide Kitchen In and show only Complete Order.
                  if (_currentCart.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        if (!cartState.isStaticQrPayAtCounter) ...[
                          // Kitchen In
                          Expanded(
                            child: _buildKitchenInButton(
                              pending: cartState.hasPendingKitchenWork,
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        // Complete Order
                        Expanded(
                          child: GestureDetector(
                            onTap: _handleCompleteOrder,
                            child: Container(
                              height: 48,
                              decoration: BoxDecoration(
                                color: AppConstants.posGreen,
                                borderRadius: BorderRadius.circular(12),
                                boxShadow: [
                                  BoxShadow(
                                    color: AppConstants.posGreen.withValues(
                                      alpha: 0.3,
                                    ),
                                    blurRadius: 8,
                                    offset: const Offset(0, 3),
                                  ),
                                ],
                              ),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  const Icon(
                                    Icons.check_circle_rounded,
                                    size: 19,
                                    color: Colors.white,
                                  ),
                                  const SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      cartState.isStaticQrPayAtCounter
                                          ? 'Complete Order'
                                          : 'Complete',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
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

  /// The Kitchen In control, coloured by whether a press would print anything.
  ///
  /// Grey is not "disabled": the button still responds, and says why nothing
  /// happened. A control that ignores taps outright is indistinguishable from
  /// a frozen screen, and on a busy pass that is the reading people reach for.
  Widget _buildKitchenInButton({required bool pending}) {
    const orange = Color(0xFFF59E0B);
    const grey = Color(0xFF9CA3AF);
    final background = pending ? orange : grey;

    return GestureDetector(
      onTap: _handleKitchenIn,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 48,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            // The lift comes off with the colour. A grey button that still
            // floats reads as the primary action of the panel, which is the
            // opposite of what grey is saying.
            if (pending)
              BoxShadow(
                color: orange.withValues(alpha: 0.3),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
          ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.kitchen_rounded, size: 19, color: Colors.white),
            const SizedBox(width: 6),
            // Flexible: the label is 5px too wide for the cart panel once both
            // footer buttons render.
            Flexible(
              child: Text(
                'Kitchen In',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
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
              Icons.restaurant_menu_rounded,
              size: 32,
              color: Color(0xFF9CA3AF),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Cart is empty',
            style: GoogleFonts.inter(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 4),
          Text(
            'Tap a product to add it',
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AppConstants.posTextLight,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  String? _buildDineInItemTaxLabel(_DineInCartItem item) {
    final hist = item.historicalTaxSnapshot;
    if (hist != null) {
      if (!hist.productTaxEnabled) return null;
      final pctStr = hist.productTaxPercentage != null
          ? '${formatTaxPercentLabel(hist.productTaxPercentage!)}%'
          : '';
      final name = (hist.productTaxName ?? '').trim();
      final suffix = (name.isNotEmpty && pctStr.isNotEmpty)
          ? '$name ($pctStr)'
          : (pctStr.isNotEmpty ? pctStr : name);
      return suffix.isNotEmpty ? 'Product Tax: $suffix' : 'Product Tax';
    }
    if (_productBasedTaxEnabled && item.product.productTaxEnabled) {
      return 'Product Tax: ${item.product.productTaxBadgeLabel}';
    }
    return null;
  }

  Future<void> _openItemNoteEditor(_DineInCartItem item) async {
    final result = await showItemNoteDialog(
      context,
      productName: item.product.name,
      initialNote: item.notes,
    );
    if (result == null || !mounted) return;
    setState(() {
      item.notes = normalizeItemNote(result);
      if (_cartTable != null) {
        _stateFor(_cartTable!.id).hasLocalEdits = true;
      }
    });
  }

  Future<void> _openItemNoteViewer(_DineInCartItem item) async {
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

  Widget _buildCartItem(_DineInCartItem item) {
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
                  final oldKey = item.kitchenKey;
                  item.applyProportionalPrice(newTotal);
                  final newKey = item.kitchenKey;
                  if (_cartTable != null) {
                    final tableState = _stateFor(_cartTable!.id);
                    tableState.hasLocalEdits = true;
                    if (oldKey != newKey &&
                        tableState.kitchenSent.containsKey(oldKey)) {
                      final prevSent = tableState.kitchenSent[oldKey] ?? 0;
                      final moveQty =
                          prevSent < item.quantity ? prevSent : item.quantity;
                      if (moveQty > 0) {
                        final remaining = prevSent - moveQty;
                        if (remaining <= 0) {
                          tableState.kitchenSent.remove(oldKey);
                        } else {
                          tableState.kitchenSent[oldKey] = remaining;
                        }
                        tableState.kitchenSent[newKey] =
                            (tableState.kitchenSent[newKey] ?? 0) + moveQty;
                      }
                    }
                    if (tableState.activeOrderId != null &&
                        tableState.activeOrderId! > 0) {
                      tableState.hasPriceEdits = true;
                    }
                  }
                });
                if (_cartTable != null) {
                  _revalidateTableCoupon(_stateFor(_cartTable!.id));
                }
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
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ),
          if (_buildDineInItemTaxLabel(item) != null)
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
                  _buildDineInItemTaxLabel(item)!,
                  style: GoogleFonts.inter(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF047857),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildVoidedItemsSection(_TableCartState cartState) {
    if (cartState.voidedItems.isEmpty) return const SizedBox.shrink();

    final totalVoidedCount =
        cartState.voidedItems.fold<int>(0, (sum, i) => sum + i.quantity);

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFECACA)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: AppConstants.posRed.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Icon(
                  Icons.remove_shopping_cart_rounded,
                  size: 14,
                  color: AppConstants.posRed,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'Void',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posRed,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppConstants.posRed,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$totalVoidedCount voided',
                  style: GoogleFonts.inter(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Divider(height: 1, color: Color(0xFFFECACA)),
          const SizedBox(height: 6),
          for (final item in cartState.voidedItems) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.productName,
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF991B1B),
                            decoration: TextDecoration.lineThrough,
                            decorationColor: AppConstants.posRed,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        for (final c in item.comboItemNames)
                          Text(
                            '> $c',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: const Color(0xFFD97706),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        for (final m in item.modifierNames)
                          Text(
                            '• $m',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: const Color(0xFFFCA5A5)),
                    ),
                    child: Text(
                      'Qty: ${item.quantity}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posRed,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  int _totalAppliedCouponsQty(_TableCartState cartState) =>
      cartState.appliedCoupons.fold<int>(0, (s, e) => s + e.quantity);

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
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );
  }

  // ── DISCOUNT DIALOG ──────────────────────────────────────────

  void _openDiscountDialog(_TableCartState cartState) async {
    final result = await showDiscountDialog(
      context,
      currentType: cartState.discountType,
      currentValue: cartState.discountValue,
      subtotal: cartState.subtotal,
    );

    if (result != null) {
      setState(() {
        if (result.remove || result.type == 'none' || result.value <= 0) {
          cartState.discountType = 'none';
          cartState.discountValue = 0.0;
        } else {
          cartState.discountType = result.type;
          cartState.discountValue = result.value;
        }
        cartState.hasLocalEdits = true;
      });
      _revalidateTableCoupon(cartState);
    }
  }
}
// ══════════════════════════════════════════════════════
//  DASHED DIVIDER
// ══════════════════════════════════════════════════════

class _DashedDivider extends StatelessWidget {
  const _DashedDivider();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, c) {
        const dashW = 5.0;
        const gap = 4.0;
        final count = (c.maxWidth / (dashW + gap)).floor();
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: List.generate(
            count,
            (_) => Container(
              width: dashW,
              height: 1,
              color: const Color(0xFFE0E0E0),
            ),
          ),
        );
      },
    );
  }
}

// ══════════════════════════════════════════════════════
//  FLOOR REFRESH BUTTON
// ══════════════════════════════════════════════════════

class _FloorRefreshButton extends StatefulWidget {
  final VoidCallback onRefresh;

  const _FloorRefreshButton({required this.onRefresh});

  @override
  State<_FloorRefreshButton> createState() => _FloorRefreshButtonState();
}

class _FloorRefreshButtonState extends State<_FloorRefreshButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: FloorPlanState.instance,
      builder: (context, _) {
        final busy = FloorPlanState.instance.isRefreshing;

        if (busy && !_spin.isAnimating) {
          _spin.repeat();
        } else if (!busy && _spin.isAnimating) {
          _spin.stop();
          _spin.reset();
        }

        return Tooltip(
          message: busy
              ? 'Refreshing floors and tables…'
              : 'Refresh floor plan from server',
          child: InkWell(
            onTap: busy ? null : widget.onRefresh,
            borderRadius: BorderRadius.circular(20),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: busy
                    ? const Color(0xFFF3F4F6)
                    : AppConstants.posGreenLight,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: busy
                      ? AppConstants.posBorderMedium
                      : AppConstants.posGreenBorder,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RotationTransition(
                    turns: _spin,
                    child: Icon(
                      Icons.refresh_rounded,
                      size: 15,
                      color: busy
                          ? AppConstants.posTextLight
                          : AppConstants.posGreenDark,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    busy ? 'Refreshing…' : 'Refresh',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: busy
                          ? AppConstants.posTextLight
                          : AppConstants.posGreenDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ResolvedFloorTable {
  final TableModel table;
  final double left;
  final double top;
  final double width;
  final double height;

  const _ResolvedFloorTable({
    required this.table,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });
}

/// Subtle proportional grid painter matching Floor Plan Editor Mode.
class _FloorPlanGridPainter extends CustomPainter {
  final double gridSize;

  const _FloorPlanGridPainter({this.gridSize = 20.0});

  @override
  void paint(Canvas canvas, Size size) {
    final linePaint = Paint()
      ..color = const Color(0xFFF1F5F9)
      ..strokeWidth = 1.0;

    for (double x = 0; x <= size.width; x += gridSize) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), linePaint);
    }

    for (double y = 0; y <= size.height; y += gridSize) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _FloorPlanGridPainter oldDelegate) =>
      oldDelegate.gridSize != gridSize;
}


