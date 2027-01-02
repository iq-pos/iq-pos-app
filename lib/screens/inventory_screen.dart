import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/category_model.dart';
import '../models/modifier_model.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../models/tax_model.dart';
import '../services/business_module_service.dart';
import '../services/product_lookup_service.dart';
import '../services/product_service.dart';
import '../services/settings_service.dart';
import '../services/terminal_service.dart';
import '../state/product_catalog.dart';
import '../utils/api_error_helper.dart';
import '../utils/currency.dart';
import '../widgets/api_error_dialog.dart';
import '../widgets/app_dropdown.dart';
import '../widgets/custom_on_screen_keyboard.dart';
import '../widgets/image_upload_field.dart';
import '../widgets/inventory_modifier_drawers.dart';
import '../widgets/inventory_variation_section.dart';
import '../widgets/product_image.dart';
import '../utils/serving_schedule_helper.dart';
import '../widgets/serving_schedule_pickers.dart';

enum _InventoryDrawerMode {
  product,
  modifier,
  modifierSet,
}

enum _ScheduleSelectorMode {
  none,
  startDate,
  endDate,
  startTime,
  endTime,
  days,
}

class InventoryScreen extends StatefulWidget {
  const InventoryScreen({super.key});

  @override
  State<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends State<InventoryScreen>
    with SingleTickerProviderStateMixin {
  bool get _isSubTerminal => TerminalService.instance.current?.isSub ?? false;

  bool _isLoading = true;
  InventorySectionTab _activeTab = InventorySectionTab.products;
  List<ProductModel> _products = [];
  List<ProductModel> _allAvailableProducts = [];
  List<CategoryModel> _allCategories = [];
  List<ModifierModel> _modifiers = [];
  List<ModifierSetModel> _modifierSets = [];
  InventoryStats _stats = InventoryStats();
  int _currentPage = 1;
  int _totalPages = 1;
  int _totalCount = 0;
  final int _limit = 40;
  String _searchQuery = '';
  String _selectedStatusFilter = '';
  String _selectedCategoryFilter = 'All';
  final TextEditingController _searchCtrl = TextEditingController();

  // Slide-out Drawer Animation Controller
  late AnimationController _drawerAnimCtrl;
  late Animation<Offset> _drawerSlideAnim;
  bool _isDrawerOpen = false;
  _InventoryDrawerMode _drawerMode = _InventoryDrawerMode.product;
  ProductModel? _editingProduct;

  // Left-Side Custom Keyboard & Serving Schedule Selector State
  bool _isKeyboardOpen = false;
  TextEditingController? _activeInputCtrl;
  String _activeInputLabel = '';
  bool _isNumericKeyboard = false;
  _ScheduleSelectorMode _activeScheduleSelector = _ScheduleSelectorMode.none;

  // Product Type State ('normal' | 'modifier' | 'combo')
  String _currentProductType = 'normal';

  // Drawer Form Controllers
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _subtitleCtrl = TextEditingController();
  /// Doubles as the product's barcode value — the label carries the SKU and a
  /// scan reads it straight back. There is no separate barcode field, because
  /// there is no separate barcode.
  final _skuCtrl = TextEditingController();

  final _brandCtrl = TextEditingController();
  final _priceCtrl = TextEditingController();
  final _stockCtrl = TextEditingController();
  bool _trackStock = false;
  bool _labelPrinterEnabled = false;
  bool _productTaxEnabled = false;
  bool _hasVariations = false;
  List<int> _selectedVarAttrIds = [];
  Map<int, Set<int>> _selectedVarOptionsByAttr = {};
  List<ProductVariationModel> _variationDrafts = [];
  String _productTaxType = 'custom';
  int? _productTaxId;
  int? _productTaxGroupId;
  final _productTaxNameCtrl = TextEditingController();
  final _productTaxPctCtrl = TextEditingController();
  final _servingSequenceCtrl = TextEditingController();
  String? _servingStartDate;
  String? _servingEndDate;
  String? _servingStartTime;
  String? _servingEndTime;
  String? _servingDays;

  /// URL of the uploaded product image, set by [ImageUploadField]. Images only
  /// ever arrive by uploading a file from the device — never by pasting a link.
  String? _productImageUrl;
  int? _selectedCategoryId;
  String _productStatus = 'Active';
  bool _isSavingProduct = false;

  /// Products whose availability toggle is mid-flight, so the row can show a
  /// spinner and refuse a second tap before the first has landed.
  final Set<int> _togglingStockIds = {};

  // Centralized Modifier Drawer State
  ModifierModel? _editingModifier;
  final _modifierFormKey = GlobalKey<FormState>();
  final _modNameCtrl = TextEditingController();
  final _modPriceCtrl = TextEditingController();
  String _modStatus = 'Active';
  bool _isSavingModifier = false;

  // Centralized Modifier Set Drawer State
  ModifierSetModel? _editingModifierSet;
  final _modifierSetFormKey = GlobalKey<FormState>();
  final _setNameCtrl = TextEditingController();
  final _setMinCtrl = TextEditingController(text: '0');
  final _setMaxCtrl = TextEditingController(text: '1');
  final _setProdSearchCtrl = TextEditingController();
  final _setModSearchCtrl = TextEditingController();
  String _setStatus = 'Active';
  final Set<int> _setSelectedProductIds = {};
  final Set<int> _setSelectedModifierIds = {};
  bool _isSavingModifierSet = false;

  // Combo Selection (for 'combo' product type)
  List<int> _selectedComboItemIds = [];
  final _comboSearchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    ProductCatalog.instance.addListener(_onCatalogChanged);
    BusinessModuleService.instance.configNotifier.addListener(_onTaxMetaChanged);
    SettingsService.instance.productBasedTaxAllowedNotifier.addListener(_onTaxMetaChanged);
    SettingsService.instance.productBasedTaxEnabledNotifier.addListener(_onTaxMetaChanged);
    SettingsService.instance.taxesNotifier.addListener(_onTaxMetaChanged);
    SettingsService.instance.taxGroupsNotifier.addListener(_onTaxMetaChanged);
    _drawerAnimCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _drawerSlideAnim =
        Tween<Offset>(begin: const Offset(1.0, 0.0), end: Offset.zero).animate(
          CurvedAnimation(parent: _drawerAnimCtrl, curve: Curves.easeInOut),
        );

    _loadDataFromCatalog();
    unawaited(ProductCatalog.instance.ensureLoaded());
    unawaited(SettingsService.instance.getLocalTaxes());
    unawaited(SettingsService.instance.getLocalTaxGroups());
    unawaited(SettingsService.instance.getProductBasedTaxEnabled());
  }

  void _onTaxMetaChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    ProductCatalog.instance.removeListener(_onCatalogChanged);
    BusinessModuleService.instance.configNotifier.removeListener(_onTaxMetaChanged);
    SettingsService.instance.productBasedTaxAllowedNotifier.removeListener(_onTaxMetaChanged);
    SettingsService.instance.productBasedTaxEnabledNotifier.removeListener(_onTaxMetaChanged);
    SettingsService.instance.taxesNotifier.removeListener(_onTaxMetaChanged);
    SettingsService.instance.taxGroupsNotifier.removeListener(_onTaxMetaChanged);
    _drawerAnimCtrl.dispose();
    _searchCtrl.dispose();
    _nameCtrl.dispose();
    _subtitleCtrl.dispose();
    _skuCtrl.dispose();
    _brandCtrl.dispose();
    _priceCtrl.dispose();
    _stockCtrl.dispose();
    _productTaxNameCtrl.dispose();
    _productTaxPctCtrl.dispose();
    _servingSequenceCtrl.dispose();
    _comboSearchCtrl.dispose();
    _modNameCtrl.dispose();
    _modPriceCtrl.dispose();
    _setNameCtrl.dispose();
    _setMinCtrl.dispose();
    _setMaxCtrl.dispose();
    _setProdSearchCtrl.dispose();
    _setModSearchCtrl.dispose();
    super.dispose();
  }

  void _activateKeyboard({
    required TextEditingController controller,
    required String label,
    bool isNumeric = false,
  }) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    setState(() {
      _activeScheduleSelector = _ScheduleSelectorMode.none;
      _activeInputCtrl = controller;
      _activeInputLabel = label;
      _isNumericKeyboard = isNumeric;
      _isKeyboardOpen = screenWidth >= 600;
    });

    if (screenWidth < 600) {
      showDialog<void>(
        context: context,
        builder: (dlgCtx) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.all(12),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: CustomOnScreenKeyboard(
              controller: controller,
              fieldLabel: label,
              isNumeric: isNumeric,
              keyHeight: 44.0,
              onClose: () => Navigator.of(dlgCtx).pop(),
            ),
          ),
        ),
      );
    }
  }

  void _activateScheduleSelector(
    _ScheduleSelectorMode mode, {
    required double screenWidth,
  }) {
    if (screenWidth >= 600) {
      setState(() {
        _isKeyboardOpen = false;
        _activeInputCtrl = null;
        _activeInputLabel = '';
        _isNumericKeyboard = false;
        _activeScheduleSelector = mode;
      });
      return;
    }

    showDialog<void>(
      context: context,
      builder: (dlgCtx) => Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: StatefulBuilder(
            builder: (ctx, setDialogState) => _buildSchedulePopupWidget(
              mode,
              onClose: () => Navigator.of(dlgCtx).pop(),
              onUpdated: () => setDialogState(() {}),
            ),
          ),
        ),
      ),
    );
  }

  void _clearServingSchedule() {
    setState(() {
      _servingStartDate = null;
      _servingEndDate = null;
      _servingStartTime = null;
      _servingEndTime = null;
      _servingDays = null;
      _servingSequenceCtrl.clear();
      if (_activeInputCtrl == _servingSequenceCtrl) {
        _isKeyboardOpen = false;
        _activeInputCtrl = null;
        _activeInputLabel = '';
      }
      _activeScheduleSelector = _ScheduleSelectorMode.none;
    });
  }

  Widget _buildSchedulePopupWidget(
    _ScheduleSelectorMode mode, {
    required VoidCallback onClose,
    VoidCallback? onUpdated,
  }) {
    switch (mode) {
      case _ScheduleSelectorMode.startDate:
        return ServingCalendarPopup(
          key: const ValueKey('serving_start_date_popup'),
          title: 'Select Serving Start Date',
          selectedYmd: _servingStartDate,
          rangeStartYmd: _servingStartDate,
          rangeEndYmd: _servingEndDate,
          onDateChanged: (ymd) {
            setState(() => _servingStartDate = ymd);
            onUpdated?.call();
          },
          onClose: onClose,
        );
      case _ScheduleSelectorMode.endDate:
        return ServingCalendarPopup(
          key: const ValueKey('serving_end_date_popup'),
          title: 'Select Serving End Date',
          selectedYmd: _servingEndDate,
          rangeStartYmd: _servingStartDate,
          rangeEndYmd: _servingEndDate,
          onDateChanged: (ymd) {
            setState(() => _servingEndDate = ymd);
            onUpdated?.call();
          },
          onClose: onClose,
        );
      case _ScheduleSelectorMode.startTime:
        return ServingClockPopup(
          key: const ValueKey('serving_start_time_popup'),
          title: 'Select Serving Start Time',
          selectedTimeHms: _servingStartTime,
          onTimeChanged: (hms) {
            setState(() => _servingStartTime = hms);
            onUpdated?.call();
          },
          onClose: onClose,
        );
      case _ScheduleSelectorMode.endTime:
        return ServingClockPopup(
          key: const ValueKey('serving_end_time_popup'),
          title: 'Select Serving End Time',
          selectedTimeHms: _servingEndTime,
          onTimeChanged: (hms) {
            setState(() => _servingEndTime = hms);
            onUpdated?.call();
          },
          onClose: onClose,
        );
      case _ScheduleSelectorMode.days:
        return ServingDaysPopup(
          key: const ValueKey('serving_days_popup'),
          selectedDaysCsv: _servingDays,
          onDaysChanged: (csv) {
            setState(() => _servingDays = csv);
            onUpdated?.call();
          },
          onClose: onClose,
        );
      case _ScheduleSelectorMode.none:
        return const SizedBox.shrink();
    }
  }

  List<_FormFieldItem> _getFormFieldsList() {
    if (_drawerMode == _InventoryDrawerMode.modifier) {
      return [
        _FormFieldItem(controller: _modNameCtrl, label: 'Modifier Name', isNumeric: false),
        _FormFieldItem(controller: _modPriceCtrl, label: 'Modifier Price', isNumeric: true),
      ];
    }
    if (_drawerMode == _InventoryDrawerMode.modifierSet) {
      return [
        _FormFieldItem(controller: _setNameCtrl, label: 'Modifier Set Name', isNumeric: false),
        _FormFieldItem(controller: _setMinCtrl, label: 'Minimum Selection', isNumeric: true),
        _FormFieldItem(controller: _setMaxCtrl, label: 'Maximum Selection', isNumeric: true),
      ];
    }

    final list = <_FormFieldItem>[
      _FormFieldItem(controller: _nameCtrl, label: 'Product Name', isNumeric: false),
      _FormFieldItem(controller: _subtitleCtrl, label: 'Subtitle / Collection Name', isNumeric: false),
      _FormFieldItem(controller: _priceCtrl, label: 'Base Price', isNumeric: true),
    ];

    if (_trackStock) {
      list.add(_FormFieldItem(controller: _stockCtrl, label: 'Stock Quantity', isNumeric: true));
    }

    list.add(_FormFieldItem(controller: _servingSequenceCtrl, label: 'Serving Sequence', isNumeric: true));
    list.add(_FormFieldItem(controller: _skuCtrl, label: 'SKU / Barcode', isNumeric: false));
    list.add(_FormFieldItem(controller: _brandCtrl, label: 'Brand', isNumeric: false));

    return list;
  }

  void _goToNextField() {
    final fields = _getFormFieldsList();
    if (fields.isEmpty) return;

    int index = fields.indexWhere((f) => f.controller == _activeInputCtrl);
    int nextIndex = (index + 1) % fields.length;
    final nextField = fields[nextIndex];
    _activateKeyboard(
      controller: nextField.controller,
      label: nextField.label,
      isNumeric: nextField.isNumeric,
    );
  }

  void _goToPrevField() {
    final fields = _getFormFieldsList();
    if (fields.isEmpty) return;

    int index = fields.indexWhere((f) => f.controller == _activeInputCtrl);
    int prevIndex = (index - 1 + fields.length) % fields.length;
    final prevField = fields[prevIndex];
    _activateKeyboard(
      controller: prevField.controller,
      label: prevField.label,
      isNumeric: prevField.isNumeric,
    );
  }

  void _onCatalogChanged() {
    if (!mounted) return;
    _loadDataFromCatalog();
  }

  void _loadDataFromCatalog({int? page}) {
    if (page != null) _currentPage = page;
    final allProds = ProductCatalog.instance.products;
    final allCats = ProductCatalog.instance.categories;
    final allMods = ProductCatalog.instance.modifiers;
    final allSets = ProductCatalog.instance.modifierSets;

    _allCategories = allCats;
    _allAvailableProducts = allProds;

    final query = _searchQuery.trim().toLowerCase();
    final statusFilter = _selectedStatusFilter.trim().toLowerCase();
    final catFilter = _selectedCategoryFilter.trim().toLowerCase();

    // Find category ID if selected
    int? matchedCatId;
    if (catFilter.isNotEmpty && catFilter != 'all') {
      final match = allCats.where((c) => c.name.toLowerCase() == catFilter).firstOrNull;
      if (match != null) matchedCatId = match.id;
    }

    final filtered = allProds.where((p) {
      // Category filter
      if (catFilter.isNotEmpty && catFilter != 'all') {
        final matchesCatName = p.categoryName != null && p.categoryName!.toLowerCase() == catFilter;
        final matchesCatId = matchedCatId != null && p.categoryId == matchedCatId;
        if (!matchesCatName && !matchesCatId) {
          return false;
        }
      }

      // Status filter
      if (statusFilter.isNotEmpty && p.status.toLowerCase() != statusFilter) {
        return false;
      }

      // Search query filter (matches product fields or assigned modifier sets/modifiers)
      if (query.isNotEmpty) {
        final name = p.name.toLowerCase();
        final sku = (p.sku ?? '').toLowerCase();
        final brand = (p.brand ?? '').toLowerCase();
        final subtitle = (p.subtitle ?? '').toLowerCase();
        final matchesAssignedMod = _assignedModifierSetsForProduct(
          p,
          catalogMods: allMods,
          catalogSets: allSets,
        ).any(
          (s) =>
              s.name.toLowerCase().contains(query) ||
              s.modifiers.any((m) => m.name.toLowerCase().contains(query)),
        );
        if (!name.contains(query) &&
            !sku.contains(query) &&
            !brand.contains(query) &&
            !subtitle.contains(query) &&
            !matchesAssignedMod) {
          return false;
        }
      }
      return true;
    }).toList();

    // Surface newly synchronized / recently updated products first instead of
    // leaving them behind older IDs past page 1.
    filtered.sort((a, b) {
      final aTime = a.updatedAt != null ? DateTime.tryParse(a.updatedAt!) : null;
      final bTime = b.updatedAt != null ? DateTime.tryParse(b.updatedAt!) : null;
      if (aTime != null && bTime != null) {
        final cmp = bTime.compareTo(aTime);
        if (cmp != 0) return cmp;
      } else if (bTime != null) {
        return 1;
      } else if (aTime != null) {
        return -1;
      }
      return b.id.compareTo(a.id);
    });

    _modifiers = allMods.where((m) {
      if (statusFilter.isNotEmpty && m.status.toLowerCase() != statusFilter) {
        return false;
      }
      if (query.isNotEmpty && !m.name.toLowerCase().contains(query)) {
        return false;
      }
      return true;
    }).toList();

    _modifierSets = allSets.where((ms) {
      if (statusFilter.isNotEmpty && ms.status.toLowerCase() != statusFilter) {
        return false;
      }
      if (query.isNotEmpty && !ms.name.toLowerCase().contains(query)) {
        return false;
      }
      return true;
    }).toList();

    _totalCount = filtered.length;
    _totalPages = (filtered.isEmpty ? 1 : ((filtered.length - 1) ~/ _limit) + 1);
    if (_currentPage > _totalPages) _currentPage = _totalPages;
    if (_currentPage < 1) _currentPage = 1;

    final start = (_currentPage - 1) * _limit;
    _products = filtered.skip(start).take(_limit).toList();

    _stats = InventoryStats(
      totalProducts: allProds.length,
      totalCategories: allCats.length,
      activeItems: allProds.where((p) => p.isActive).length,
    );

    _isLoading = ProductCatalog.instance.isInitialLoading;
    setState(() {});
  }

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: GoogleFonts.inter(color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
        backgroundColor: isError ? AppConstants.posRed : AppConstants.posGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // ── ADD NEW SELECTION MODAL (Normal, Combo, Add Modifier, Add Modifier Set) ──
  void _showProductTypeSelectionDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        contentPadding: const EdgeInsets.all(24),
        title: Column(
          children: [
            Text(
              'Add New',
              style: GoogleFonts.inter(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 4),
            Text(
              'Choose what you would like to create:',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
        content: SizedBox(
          width: 450,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 8),
                // Option 1: Normal Product
                _productTypeOptionCard(
                  title: 'Normal Product',
                  description:
                      'Standard menu product with price, category, and stock.',
                  icon: Icons.inventory_2_outlined,
                  color: AppConstants.posGreen,
                  onTap: () {
                    Navigator.pop(ctx);
                    _openProductDrawer(productType: 'normal');
                  },
                ),
                const SizedBox(height: 12),

                // Option 2: Combo Product
                _productTypeOptionCard(
                  title: 'Combo Product',
                  description:
                      'Create a combo bundle by selecting included products.',
                  icon: Icons.fastfood_rounded,
                  color: const Color(0xFFF59E0B),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openProductDrawer(productType: 'combo');
                  },
                ),
                const SizedBox(height: 12),

                // Option 3: Add Modifier
                _productTypeOptionCard(
                  title: 'Add Modifier',
                  description:
                      'Create an individual add-on option (name, price, status).',
                  icon: Icons.tune_rounded,
                  color: const Color(0xFF2563EB),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openModifierDrawer();
                  },
                ),
                const SizedBox(height: 12),

                // Option 4: Add Modifier Set
                _productTypeOptionCard(
                  title: 'Add Modifier Set',
                  description:
                      'Group modifiers with min/max limits and link normal products.',
                  icon: Icons.layers_rounded,
                  color: const Color(0xFF8B5CF6),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openModifierSetDrawer();
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _productTypeOptionCard({
    required String title,
    required String description,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: 0.2), width: 1.5),
          ),
          child: Row(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: Colors.white, size: 24),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      description,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: color),
            ],
          ),
        ),
      ),
    );
  }

  // ── RIGHT SIDE SLIDE-OUT DRAWER CONTROLS ──
  void _openProductDrawer({
    ProductModel? product,
    String productType = 'normal',
  }) {
    setState(() {
      _drawerMode = _InventoryDrawerMode.product;
      _editingModifier = null;
      _editingModifierSet = null;
      _editingProduct = product;
      _currentProductType = product != null
          ? (product.productType == 'combo' ? 'combo' : 'normal')
          : (productType == 'combo' ? 'combo' : 'normal');
      _nameCtrl.text = product?.name ?? '';
      _subtitleCtrl.text = product?.subtitle ?? '';
      _skuCtrl.text = product?.sku ?? '';
      _brandCtrl.text = product?.brand ?? '';
      _priceCtrl.text = product != null ? product.price.toString() : '';
      _trackStock = product?.trackStock ?? false;
      _labelPrinterEnabled = product?.labelPrinterEnabled ?? false;
      _productTaxEnabled = product?.productTaxEnabled ?? false;
      final rawTaxType = (product?.productTaxType ?? '').trim().toLowerCase();
      _productTaxType =
          (rawTaxType == 'tax' || rawTaxType == 'tax_group' || rawTaxType == 'custom')
              ? rawTaxType
              : 'custom';
      _productTaxId = product?.productTaxId;
      _productTaxGroupId = product?.productTaxGroupId;
      _productTaxNameCtrl.text = product?.productTaxName ?? '';
      _productTaxPctCtrl.text = product?.productTaxPercentage != null
          ? formatTaxPercentLabel(product!.productTaxPercentage!)
          : '';
      _stockCtrl.text = product?.trackStock == true && product?.stock != null
          ? product!.stock.toString()
          : '';
      _servingStartDate =
          ServingScheduleHelper.normalizeDateYmd(product?.servingStartDate);
      _servingEndDate =
          ServingScheduleHelper.normalizeDateYmd(product?.servingEndDate);
      _servingStartTime =
          ServingScheduleHelper.normalizeTimeHms(product?.servingStartTime);
      _servingEndTime =
          ServingScheduleHelper.normalizeTimeHms(product?.servingEndTime);
      _servingDays =
          ServingScheduleHelper.normalizeDaysCsv(product?.servingDays);
      _servingSequenceCtrl.text = product?.servingSequence != null
          ? product!.servingSequence.toString()
          : '';
      _productImageUrl = product?.imageUrl;
      _selectedCategoryId = product?.categoryId;
      _productStatus = product?.status ?? 'Active';
      _hasVariations = product?.hasVariations ?? false;
      _selectedVarAttrIds = product != null
          ? product.variationAttributes.map((a) => a.id).where((id) => id > 0).toList()
          : [];
      final varOptsMap = <int, Set<int>>{};
      if (product != null) {
        for (final v in product.variations) {
          for (final o in v.options) {
            if (!_selectedVarAttrIds.contains(o.attributeId) && o.attributeId > 0) {
              _selectedVarAttrIds.add(o.attributeId);
            }
            varOptsMap.putIfAbsent(o.attributeId, () => <int>{}).add(o.optionId);
          }
        }
      }
      _selectedVarOptionsByAttr = varOptsMap;
      _variationDrafts = product != null
          ? List<ProductVariationModel>.from(product.variations)
          : [];

      // Populate Combo Selection
      if (_currentProductType == 'combo') {
        _selectedComboItemIds = product != null
            ? product.comboItems.map((c) => c.id).toList()
            : [];
      } else {
        _selectedComboItemIds = [];
      }
      _comboSearchCtrl.clear();

      _activateDrawerState();
    });
    if (SettingsService.instance.cachedTaxes.isEmpty) {
      unawaited(SettingsService.instance.getLocalTaxes());
    }
    if (SettingsService.instance.cachedTaxGroups.isEmpty) {
      unawaited(SettingsService.instance.getLocalTaxGroups());
    }
    _finishOpenDrawer();
  }

  void _openModifierDrawer({ModifierModel? modifier}) {
    setState(() {
      _drawerMode = _InventoryDrawerMode.modifier;
      _editingProduct = null;
      _editingModifierSet = null;
      _editingModifier = modifier;
      _modNameCtrl.text = modifier?.name ?? '';
      _modPriceCtrl.text = modifier != null ? modifier.price.toString() : '';
      _modStatus = modifier?.status ?? 'Active';

      _activateDrawerState();
    });
    if (SettingsService.instance.cachedTaxes.isEmpty) {
      unawaited(SettingsService.instance.getLocalTaxes());
    }
    if (SettingsService.instance.cachedTaxGroups.isEmpty) {
      unawaited(SettingsService.instance.getLocalTaxGroups());
    }
    _finishOpenDrawer();
  }

  void _openModifierSetDrawer({ModifierSetModel? modifierSet}) {
    setState(() {
      _drawerMode = _InventoryDrawerMode.modifierSet;
      _editingProduct = null;
      _editingModifier = null;
      _editingModifierSet = modifierSet;
      _setNameCtrl.text = modifierSet?.name ?? '';
      _setMinCtrl.text = (modifierSet?.minSelection ?? 0).toString();
      _setMaxCtrl.text = (modifierSet?.maxSelection ?? 1).toString();
      _setStatus = modifierSet?.status ?? 'Active';
      _setSelectedProductIds
        ..clear()
        ..addAll(modifierSet?.productIds ?? const []);
      _setSelectedModifierIds
        ..clear()
        ..addAll(modifierSet?.modifierIds ?? const []);
      _setProdSearchCtrl.clear();
      _setModSearchCtrl.clear();

      _activateDrawerState();
    });
    if (SettingsService.instance.cachedTaxes.isEmpty) {
      unawaited(SettingsService.instance.getLocalTaxes());
    }
    if (SettingsService.instance.cachedTaxGroups.isEmpty) {
      unawaited(SettingsService.instance.getLocalTaxGroups());
    }
    _finishOpenDrawer();
  }

  void _activateDrawerState() {
    _isDrawerOpen = true;
    _isKeyboardOpen = false;
    _activeScheduleSelector = _ScheduleSelectorMode.none;
    _activeInputCtrl = null;
    _activeInputLabel = '';
    _isNumericKeyboard = false;
  }

  void _finishOpenDrawer() {
    ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    _drawerAnimCtrl.forward();
  }

  void _closeProductDrawer() {
    _drawerAnimCtrl.reverse().then((_) {
      if (mounted) {
        setState(() {
          _isDrawerOpen = false;
          _isKeyboardOpen = false;
          _activeScheduleSelector = _ScheduleSelectorMode.none;
          _activeInputCtrl = null;
          _activeInputLabel = '';
          _editingProduct = null;
          _editingModifier = null;
          _editingModifierSet = null;
          _servingStartDate = null;
          _servingEndDate = null;
          _servingStartTime = null;
          _servingEndTime = null;
          _servingDays = null;
          _servingSequenceCtrl.clear();
          _comboSearchCtrl.clear();
          _setProdSearchCtrl.clear();
          _setModSearchCtrl.clear();
          _selectedComboItemIds.clear();
        });
      }
    });
  }

  Future<void> _saveModifier() async {
    if (!_modifierFormKey.currentState!.validate()) return;
    final cleanName = _modNameCtrl.text.trim();
    final price = double.tryParse(_modPriceCtrl.text.trim());
    if (price == null || price < 0) {
      _showSnackBar('Modifier price must be a non-negative number.', isError: true);
      return;
    }

    setState(() => _isSavingModifier = true);
    late final Map<String, dynamic> res;
    try {
      if (_editingModifier != null) {
        res = await ProductService.instance.updateModifier(
          id: _editingModifier!.id,
          name: cleanName,
          price: price,
          status: _modStatus,
        );
      } else {
        res = await ProductService.instance.createModifier(
          name: cleanName,
          price: price,
          status: _modStatus,
        );
      }
    } catch (e) {
      res = ApiErrorHelper.fromException(e);
    }

    if (!mounted) return;
    setState(() => _isSavingModifier = false);

    if (res['success'] == true) {
      final savedRaw = res['modifier'];
      if (savedRaw is Map) {
        unawaited(
          ProductCatalog.instance.saveModifier(
            ModifierModel.fromJson(Map<String, dynamic>.from(savedRaw)),
          ),
        );
      } else {
        unawaited(ProductCatalog.instance.refresh(forceFull: true));
      }
      final wasEditing = _editingModifier != null;
      setState(() => _activeTab = InventorySectionTab.modifiers);
      _loadDataFromCatalog(page: 1);
      _closeProductDrawer();
      _showSnackBar(
        ApiErrorHelper.sanitizeSuccessMessage(
          res['message'],
          wasEditing ? 'Modifier updated successfully!' : 'Modifier added successfully!',
        ),
      );
    } else {
      await showApiErrorPopupFromResult(context, res);
    }
  }

  Future<void> _saveModifierSet() async {
    if (!_modifierSetFormKey.currentState!.validate()) return;
    final cleanName = _setNameCtrl.text.trim();
    final minSel = int.tryParse(_setMinCtrl.text.trim());
    final maxSel = int.tryParse(_setMaxCtrl.text.trim());
    if (minSel == null || minSel < 0) {
      _showSnackBar('Minimum selection must be a whole number >= 0.', isError: true);
      return;
    }
    if (maxSel == null || maxSel < 1) {
      _showSnackBar('Maximum selection must be a whole number >= 1.', isError: true);
      return;
    }
    if (minSel > maxSel) {
      _showSnackBar('Minimum selection cannot exceed Maximum selection.', isError: true);
      return;
    }
    if (_setSelectedModifierIds.isEmpty) {
      _showSnackBar('Please select at least 1 modifier for this Modifier Set.', isError: true);
      return;
    }

    setState(() => _isSavingModifierSet = true);
    late final Map<String, dynamic> res;
    try {
      final prodIds = _setSelectedProductIds.toList(growable: false);
      final modIds = _setSelectedModifierIds.toList(growable: false);
      if (_editingModifierSet != null) {
        res = await ProductService.instance.updateModifierSet(
          id: _editingModifierSet!.id,
          name: cleanName,
          productIds: prodIds,
          modifierIds: modIds,
          minSelection: minSel,
          maxSelection: maxSel,
          status: _setStatus,
        );
      } else {
        res = await ProductService.instance.createModifierSet(
          name: cleanName,
          productIds: prodIds,
          modifierIds: modIds,
          minSelection: minSel,
          maxSelection: maxSel,
          status: _setStatus,
        );
      }
    } catch (e) {
      res = ApiErrorHelper.fromException(e);
    }

    if (!mounted) return;
    setState(() => _isSavingModifierSet = false);

    if (res['success'] == true) {
      final savedRaw = res['modifier_set'];
      if (savedRaw is Map) {
        unawaited(
          ProductCatalog.instance.saveModifierSet(
            ModifierSetModel.fromJson(Map<String, dynamic>.from(savedRaw)),
          ),
        );
      } else {
        unawaited(ProductCatalog.instance.refresh(forceFull: true));
      }
      final wasEditing = _editingModifierSet != null;
      setState(() => _activeTab = InventorySectionTab.modifierSets);
      _loadDataFromCatalog(page: 1);
      _closeProductDrawer();
      _showSnackBar(
        ApiErrorHelper.sanitizeSuccessMessage(
          res['message'],
          wasEditing ? 'Modifier Set updated successfully!' : 'Modifier Set added successfully!',
        ),
      );
    } else {
      await showApiErrorPopupFromResult(context, res);
    }
  }

  void _confirmDeleteModifier(ModifierModel modifier) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete Modifier',
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        content: Text(
          'Delete "${modifier.name}"? It will be removed from Modifier Sets while keeping past order history intact.',
          style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Cancel',
              style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              late final Map<String, dynamic> res;
              try {
                res = await ProductService.instance.deleteModifier(modifier.id);
              } catch (e) {
                res = ApiErrorHelper.fromException(e);
              }
              if (!mounted) return;
              if (res['success'] == true) {
                unawaited(ProductCatalog.instance.removeModifier(modifier.id));
                _showSnackBar('Modifier deleted successfully');
              } else {
                await showApiErrorPopupFromResult(context, res);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posRed,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text(
              'Delete',
              style: GoogleFonts.inter(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteModifierSet(ModifierSetModel modifierSet) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete Modifier Set',
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        content: Text(
          'Delete "${modifierSet.name}"? All product links in this set will be removed while preserving past order and report snapshots.',
          style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Cancel',
              style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              late final Map<String, dynamic> res;
              try {
                res = await ProductService.instance.deleteModifierSet(modifierSet.id);
              } catch (e) {
                res = ApiErrorHelper.fromException(e);
              }
              if (!mounted) return;
              if (res['success'] == true) {
                unawaited(ProductCatalog.instance.removeModifierSet(modifierSet.id));
                _showSnackBar('Modifier Set deleted successfully');
              } else {
                await showApiErrorPopupFromResult(context, res);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posRed,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text(
              'Delete',
              style: GoogleFonts.inter(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _saveProduct() async {
    if (!_formKey.currentState!.validate()) return;

    // Validate Combo Selection if Combo Product
    if (_currentProductType == 'combo' && _selectedComboItemIds.isEmpty) {
      _showSnackBar(
        'Please select at least one product for the combo.',
        isError: true,
      );
      return;
    }

    if (_currentProductType != 'combo' && _hasVariations) {
      if (_selectedVarAttrIds.isEmpty || _variationDrafts.isEmpty) {
        _showSnackBar(
          'Select attributes/options and generate at least one variation combination.',
          isError: true,
        );
        return;
      }
      final seenSku = <String>{};
      final seenBc = <String>{};
      for (final v in _variationDrafts) {
        final sku = v.sku.trim();
        if (sku.isEmpty) {
          _showSnackBar(
            'Variation "${v.combinationLabel}": SKU is required (use Auto-Generate or type a SKU).',
            isError: true,
          );
          return;
        }
        if (!seenSku.add(sku.toUpperCase())) {
          _showSnackBar(
            'Duplicate variation SKU "$sku" found.',
            isError: true,
          );
          return;
        }
        final bc = (v.barcode ?? '').trim();
        if (bc.isNotEmpty && !seenBc.add(bc.toUpperCase())) {
          _showSnackBar(
            'Duplicate variation barcode "$bc" found.',
            isError: true,
          );
          return;
        }
        if (v.price < 0) {
          _showSnackBar(
            'Variation "${v.combinationLabel}": Price cannot be negative.',
            isError: true,
          );
          return;
        }
      }
    }

    final normStartDate = ServingScheduleHelper.normalizeDateYmd(_servingStartDate);
    final normEndDate = ServingScheduleHelper.normalizeDateYmd(_servingEndDate);
    if (normStartDate != null &&
        normEndDate != null &&
        normStartDate.compareTo(normEndDate) > 0) {
      _showSnackBar(
        'Serving Start Date cannot be after Serving End Date.',
        isError: true,
      );
      return;
    }
    final seqRaw = _servingSequenceCtrl.text.trim();
    int? parsedSequence;
    if (seqRaw.isNotEmpty) {
      parsedSequence = int.tryParse(seqRaw);
      if (parsedSequence == null || parsedSequence < 0) {
        _showSnackBar(
          'Serving Sequence must be a valid non-negative integer.',
          isError: true,
        );
        return;
      }
    }
    final normStartTime = ServingScheduleHelper.normalizeTimeHms(_servingStartTime);
    final normEndTime = ServingScheduleHelper.normalizeTimeHms(_servingEndTime);
    final normDays = ServingScheduleHelper.normalizeDaysCsv(_servingDays);

    final bool productTaxAllowed =
        BusinessModuleService.instance.isProductTaxEnabled();
    bool saveProductTaxEnabled = false;
    String? saveProductTaxType;
    int? saveProductTaxId;
    int? saveProductTaxGroupId;
    String? saveProductTaxName;
    double? saveProductTaxPercentage;

    if (productTaxAllowed && _productTaxEnabled) {
      saveProductTaxEnabled = true;
      saveProductTaxType = _productTaxType;
      if (_productTaxType == 'tax') {
        if (_productTaxId == null || _productTaxId! <= 0) {
          _showSnackBar('Please select a Tax for Product-Based Tax.', isError: true);
          return;
        }
        TaxItemModel? matchedTax;
        for (final t in SettingsService.instance.cachedTaxes) {
          if (t.id == _productTaxId) {
            matchedTax = t;
            break;
          }
        }
        saveProductTaxId = _productTaxId;
        saveProductTaxName = matchedTax?.name;
        saveProductTaxPercentage = matchedTax?.percentage;
      } else if (_productTaxType == 'tax_group') {
        if (_productTaxGroupId == null || _productTaxGroupId! <= 0) {
          _showSnackBar('Please select a Tax Group for Product-Based Tax.', isError: true);
          return;
        }
        TaxGroupModel? matchedGroup;
        for (final g in SettingsService.instance.cachedTaxGroups) {
          if (g.id == _productTaxGroupId) {
            matchedGroup = g;
            break;
          }
        }
        saveProductTaxGroupId = _productTaxGroupId;
        saveProductTaxName = matchedGroup?.name;
        saveProductTaxPercentage = matchedGroup?.totalPercentage;
      } else {
        final pctRaw = _productTaxPctCtrl.text.trim();
        final parsedPct = double.tryParse(pctRaw);
        if (parsedPct == null || parsedPct < 0 || parsedPct > 100) {
          _showSnackBar(
            'Enter a valid Product Tax percentage between 0 and 100.',
            isError: true,
          );
          return;
        }
        saveProductTaxType = 'custom';
        saveProductTaxPercentage = double.parse(parsedPct.toStringAsFixed(4));
        final customName = _productTaxNameCtrl.text.trim();
        saveProductTaxName = customName.isNotEmpty
            ? customName
            : (saveProductTaxPercentage == 0 ? 'Exempt (0%)' : null);
      }
    }

    setState(() => _isSavingProduct = true);

    final double price = double.tryParse(_priceCtrl.text.trim()) ?? 0.0;
    final String? imgUrl =
        (_productImageUrl != null && _productImageUrl!.isNotEmpty)
        ? _productImageUrl
        : null;

    late final Map<String, dynamic> res;
    final int? parsedStock = _trackStock ? int.tryParse(_stockCtrl.text.trim()) : null;

    try {
      if (_editingProduct != null) {
        res = await ProductService.instance.updateProduct(
          id: _editingProduct!.id,
          name: _nameCtrl.text.trim(),
          subtitle: _subtitleCtrl.text.trim(),
          categoryId: _selectedCategoryId,
          sku: _skuCtrl.text.trim(),
          brand: _brandCtrl.text.trim(),
          price: price,
          trackStock: _trackStock,
          stock: parsedStock,
          labelPrinterEnabled: _labelPrinterEnabled,
          status: _productStatus,
          imageUrl: imgUrl,
          productType: _currentProductType,
          comboItemIds: _currentProductType == 'combo'
              ? _selectedComboItemIds
              : null,
          servingStartDate: normStartDate,
          servingEndDate: normEndDate,
          servingStartTime: normStartTime,
          servingEndTime: normEndTime,
          servingDays: normDays,
          servingSequence: parsedSequence,
          includeServingSchedule: true,
          productTaxEnabled: saveProductTaxEnabled,
          productTaxType: saveProductTaxType,
          productTaxId: saveProductTaxId,
          productTaxGroupId: saveProductTaxGroupId,
          productTaxName: saveProductTaxName,
          productTaxPercentage: saveProductTaxPercentage,
          includeProductTax: productTaxAllowed,
          hasVariations: _currentProductType != 'combo' ? _hasVariations : false,
          variationAttributes: _currentProductType != 'combo' && _hasVariations
              ? [
                  for (var i = 0; i < _selectedVarAttrIds.length; i++)
                    {'attribute_id': _selectedVarAttrIds[i], 'display_order': i},
                ]
              : null,
          variations: _currentProductType != 'combo' && _hasVariations
              ? _variationDrafts.map((v) => v.toJson()).toList()
              : null,
        );
      } else {
        res = await ProductService.instance.addProduct(
          name: _nameCtrl.text.trim(),
          subtitle: _subtitleCtrl.text.trim(),
          categoryId: _selectedCategoryId,
          sku: _skuCtrl.text.trim(),
          brand: _brandCtrl.text.trim(),
          price: price,
          trackStock: _trackStock,
          stock: parsedStock,
          labelPrinterEnabled: _labelPrinterEnabled,
          status: _productStatus,
          imageUrl: imgUrl,
          productType: _currentProductType,
          comboItemIds: _currentProductType == 'combo'
              ? _selectedComboItemIds
              : null,
          servingStartDate: normStartDate,
          servingEndDate: normEndDate,
          servingStartTime: normStartTime,
          servingEndTime: normEndTime,
          servingDays: normDays,
          servingSequence: parsedSequence,
          includeServingSchedule: true,
          productTaxEnabled: saveProductTaxEnabled,
          productTaxType: saveProductTaxType,
          productTaxId: saveProductTaxId,
          productTaxGroupId: saveProductTaxGroupId,
          productTaxName: saveProductTaxName,
          productTaxPercentage: saveProductTaxPercentage,
          includeProductTax: productTaxAllowed,
          hasVariations: _currentProductType != 'combo' ? _hasVariations : false,
          variationAttributes: _currentProductType != 'combo' && _hasVariations
              ? [
                  for (var i = 0; i < _selectedVarAttrIds.length; i++)
                    {'attribute_id': _selectedVarAttrIds[i], 'display_order': i},
                ]
              : null,
          variations: _currentProductType != 'combo' && _hasVariations
              ? _variationDrafts.map((v) => v.toJson()).toList()
              : null,
        );
      }
    } catch (e) {
      res = ApiErrorHelper.fromException(e);
    }

    if (!mounted) return;
    setState(() => _isSavingProduct = false);

    if (res['success'] == true) {
      // Scans are answered from a per-session cache. A price change, or a
      // barcode moved from one product to another, has to invalidate it or the
      // till would keep ringing up the copy taken before this edit.
      ProductLookupService.instance.clearCache();

      // Incremental local sync on Primary POS: update ONLY this changed product
      // and its image in SQLite + shared state without an unnecessary full API call.
      final saved = res['product'];
      if (saved is Map) {
        final savedMap = Map<String, dynamic>.from(saved);
        unawaited(
          ProductCatalog.instance.saveProduct(
            ProductModel.fromJson(savedMap),
            authoritativeModifierSets: savedMap.containsKey('modifier_sets'),
          ),
        );
      } else {
        unawaited(ProductCatalog.instance.refresh());
      }

      final wasEditing = _editingProduct != null;
      _closeProductDrawer();
      _showSnackBar(
        ApiErrorHelper.sanitizeSuccessMessage(
          res['message'],
          wasEditing
              ? 'Product updated successfully!'
              : 'Product added successfully!',
        ),
      );
    } else {
      await showApiErrorPopupFromResult(context, res);
    }
  }

  // ── CONFIRM DELETE DIALOG ──
  // ── AVAILABILITY TOGGLE ───────────────────────────────────────

  /// Flips one product between In Stock and Out of Stock.
  ///
  /// The row is updated from the product the server returns rather than from
  /// the value that was sent, so the list always shows what was actually
  /// stored — a rejected write leaves the old state visible instead of a lie.
  Future<void> _toggleStockStatus(ProductModel product) async {
    if (_togglingStockIds.contains(product.id)) return;

    setState(() => _togglingStockIds.add(product.id));

    late final Map<String, dynamic> res;
    try {
      res = await ProductService.instance.updateStockStatus(
        id: product.id,
        outOfStock: product.isInStock,
      );
    } catch (e) {
      res = ApiErrorHelper.fromException(e);
    }

    if (!mounted) return;

    if (res['success'] == true) {
      final updated = res['product'] is Map<String, dynamic>
          ? ProductModel.fromJson(res['product'] as Map<String, dynamic>)
          : null;

      setState(() {
        _togglingStockIds.remove(product.id);
        if (updated != null) {
          final index = _products.indexWhere((p) => p.id == product.id);
          if (index >= 0) _products[index] = updated;
        }
      });

      // "Sold out" is the edit the floor needs fastest: update ONLY this product
      // in SQLite and shared state without triggering a full catalog reload.
      if (updated != null) {
        final productMap = res['product'] as Map<String, dynamic>;
        unawaited(
          ProductCatalog.instance.saveProduct(
            updated,
            authoritativeModifierSets: productMap.containsKey('modifier_sets'),
          ),
        );
      } else {
        unawaited(ProductCatalog.instance.refresh());
      }

      _showSnackBar(
        updated != null && updated.isOutOfStock
            ? '${product.name} is now out of stock'
            : '${product.name} is back in stock',
      );
    } else {
      setState(() => _togglingStockIds.remove(product.id));
      await showApiErrorPopupFromResult(context, res);
    }
  }

  /// Narrowest the table stays readable at. Below this the columns would be
  /// squeezed until badges and buttons clipped, so the row scrolls instead.
  static const double _minTableWidth = 900;

  /// Lets [table] scroll sideways when the card is narrower than
  /// [_minTableWidth], and fill the width normally when it is wider.
  ///
  /// Without this the Actions column's fixed 200px eats an ever larger share of
  /// a shrinking card until the flexible columns collapse and clip.
  Widget _horizontallyScrollable(Widget table) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth < _minTableWidth
            ? _minTableWidth
            : constraints.maxWidth;

        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(width: width, child: table),
        );
      },
    );
  }

  /// A compact icon button for the Actions column.
  ///
  /// IconButton's default 48px tap target is what overran the cell once the
  /// availability pill joined the row; this keeps a comfortable 34px target
  /// with no surrounding slack.
  Widget _iconAction({
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 34,
          height: 34,
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }

  /// Green/red availability pill in the Actions column.
  ///
  /// A tappable indicator rather than a plain dot: the status and the control
  /// that changes it are the same thing, so there is nothing to hunt for when
  /// a dish sells out mid-service.
  Widget _buildStockToggle(ProductModel product) {
    final isBusy = _togglingStockIds.contains(product.id);
    final inStock = product.isInStock;
    final color = inStock ? AppConstants.posGreen : AppConstants.posRed;

    final String displayLabel;
    if (!product.trackStock) {
      displayLabel = inStock ? 'In Stock (∞)' : 'Out of Stock';
    } else {
      final qty = product.stock ?? 0;
      if (!inStock || qty <= 0) {
        displayLabel = '0 (Out of Stock)';
      } else {
        displayLabel = '$qty in stock';
      }
    }

    final String tooltipMsg = product.trackStock
        ? 'Tracked: ${product.stock ?? 0} units available. Tap to toggle availability.'
        : (inStock ? 'Unlimited stock (∞) — tap to mark out of stock' : 'Out of stock — tap to restore');

    return Tooltip(
      message: tooltipMsg,
      child: MouseRegion(
        cursor: isBusy ? SystemMouseCursors.wait : SystemMouseCursors.click,
        child: GestureDetector(
          onTap: isBusy ? null : () => _toggleStockStatus(product),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: color.withValues(alpha: 0.45)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isBusy)
                  SizedBox(
                    width: 9,
                    height: 9,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.6,
                      color: color,
                    ),
                  )
                else
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: color,
                      shape: BoxShape.circle,
                    ),
                  ),
                const SizedBox(width: 6),
                // Flexible so the label gives way on a narrow window instead
                // of forcing the row wider than the cell.
                Flexible(
                  child: Text(
                    displayLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    softWrap: false,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _confirmDeleteProduct(ProductModel product) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete Product',
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        content: Text(
          'Are you sure you want to delete "${product.name}"? This product will be permanently removed from the database.',
          style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(
              'Cancel',
              style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              setState(() => _isLoading = true);

              late final Map<String, dynamic> res;
              try {
                res = await ProductService.instance.deleteProduct(
                  product.id,
                );
              } catch (e) {
                res = ApiErrorHelper.fromException(e);
              }
              if (!mounted) return;
              if (res['success'] == true) {
                // Otherwise a scan would keep resolving to the product that
                // has just been removed from the catalogue — and the ordering
                // screens would keep offering it for sale.
                ProductLookupService.instance.clearCache();
                // Remove ONLY this deleted product from SQLite and delete its
                // local image file without making a full Product API call.
                unawaited(ProductCatalog.instance.removeProduct(product.id));
                _showSnackBar('Product deleted successfully');
              } else {
                setState(() => _isLoading = false);
                await showApiErrorPopupFromResult(context, res);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posRed,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Text(
              'Delete',
              style: GoogleFonts.inter(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppConstants.posBackground,
      body: Stack(
        children: [
          // ── MAIN INVENTORY CONTENT ──
          Column(
            children: [
              _buildHeader(),
              Expanded(
                child: _isLoading
                    ? const Center(
                        child: CircularProgressIndicator(
                          color: AppConstants.posGreen,
                        ),
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildStatCardsRow(),
                            const SizedBox(height: 24),
                            _buildTableCard(),
                          ],
                        ),
                      ),
              ),
            ],
          ),

          // ── DIM OVERLAY WHEN RIGHT DRAWER IS OPEN ──
          if (_isDrawerOpen)
            GestureDetector(
              onTap: _closeProductDrawer,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 300),
                color: Colors.black.withValues(alpha: 0.3),
              ),
            ),

          // ── DRAWER AND CUSTOM KEYBOARD ON THE LEFT ──
          if (_isDrawerOpen)
            Positioned.fill(
              child: Builder(
                builder: (context) {
                  final screenWidth = MediaQuery.of(context).size.width;
                  // Add/Edit Product section occupies ~40% width on wide screens, full or larger width on small screens
                  final drawerWidth = screenWidth < 600
                      ? screenWidth
                      : (screenWidth * 0.40).clamp(380.0, 620.0);

                  return Row(
                    children: [
                      // LEFT SIDE: Custom On-Screen Keyboard or Serving Schedule Selector
                      if (screenWidth >= 600)
                        Expanded(
                          child: _isKeyboardOpen && _activeInputCtrl != null
                              ? GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {},
                                  child: Padding(
                                    padding: const EdgeInsets.all(20),
                                    child: Align(
                                      alignment: Alignment.center,
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 780,
                                          maxHeight: 480,
                                        ),
                                        child: CustomOnScreenKeyboard(
                                          controller: _activeInputCtrl!,
                                          fieldLabel: _activeInputLabel,
                                          isNumeric: _isNumericKeyboard,
                                          keyHeight: 48.0,
                                          onNext: _goToNextField,
                                          onPrev: _goToPrevField,
                                          onClose: () => setState(() => _isKeyboardOpen = false),
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : _activeScheduleSelector !=
                                    _ScheduleSelectorMode.none
                              ? GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {},
                                  child: Padding(
                                    padding: const EdgeInsets.all(20),
                                    child: Align(
                                      alignment: Alignment.center,
                                      child: SingleChildScrollView(
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 540,
                                          ),
                                          child: _buildSchedulePopupWidget(
                                            _activeScheduleSelector,
                                            onClose: () => setState(
                                              () => _activeScheduleSelector =
                                                  _ScheduleSelectorMode.none,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : GestureDetector(
                                  behavior: HitTestBehavior.translucent,
                                  onTap: _closeProductDrawer,
                                  child: const SizedBox.expand(),
                                ),
                        ),

                      // RIGHT SIDE: Slide-out Drawer Form
                      SizedBox(
                        width: drawerWidth,
                        child: SlideTransition(
                          position: _drawerSlideAnim,
                          child: _buildRightSideDrawer(drawerWidth),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  // ── HEADER ──
  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0))),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 720;
          final titleWidget = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Product Management',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 4),
              Text(
                'Manage your menu items, modifiers, combos, categories, and pricing.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 14,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          );

          final actionsWidget = Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // Status / Active Items Filter Dropdown Popup View
              AppDropdown<String>(
                value: _selectedStatusFilter.isEmpty ? 'All' : _selectedStatusFilter,
                width: 165,
                hint: 'All Items',
                icon: Icons.tune_rounded,
                items: const [
                  AppDropdownItem(value: 'All', label: 'All Items'),
                  AppDropdownItem(value: 'Active', label: 'Active Items'),
                  AppDropdownItem(value: 'Inactive', label: 'Inactive Items'),
                ],
                onChanged: (val) {
                  setState(() {
                    _selectedStatusFilter = (val == 'All') ? '' : val;
                  });
                  _loadDataFromCatalog(page: 1);
                },
              ),

              // Add Product Button (Hidden when logged in as a Sub-Terminal)
              if (!_isSubTerminal)
                SizedBox(
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: _showProductTypeSelectionDialog,
                    icon: const Icon(Icons.add_rounded, size: 20, color: Colors.white),
                    label: Text(
                      'Add Product',
                      style: GoogleFonts.inter(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppConstants.posGreen,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      elevation: 0,
                    ),
                  ),
                ),
            ],
          );

          if (isNarrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                titleWidget,
                const SizedBox(height: 16),
                actionsWidget,
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: titleWidget),
              const SizedBox(width: 20),
              actionsWidget,
            ],
          );
        },
      ),
    );
  }

  // ── STAT CARDS ROW ──
  Widget _buildStatCardsRow() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        // Responsive card width calculation:
        // >= 800px: 3 cards per row
        // 500px - 799px: 2 cards on row 1, 1 card on row 2
        // < 500px: 1 card per row (full width)
        final double cardWidth;
        if (totalWidth >= 800) {
          cardWidth = (totalWidth - 32) / 3;
        } else if (totalWidth >= 500) {
          cardWidth = (totalWidth - 16) / 2;
        } else {
          cardWidth = totalWidth;
        }

        final cards = [
          _statCard(
            title: 'TOTAL PRODUCTS',
            value: '${_stats.totalProducts}',
            icon: Icons.restaurant_menu_rounded,
            iconBg: const Color(0xFFEFF6FF),
            iconColor: const Color(0xFF3B82F6),
            width: cardWidth,
          ),
          _statCard(
            title: 'CATEGORIES',
            value: '${_stats.totalCategories}',
            icon: Icons.category_rounded,
            iconBg: const Color(0xFFFDF4FF),
            iconColor: const Color(0xFFC084FC),
            width: cardWidth,
          ),
          _statCard(
            title: 'ACTIVE ITEMS',
            value: '${_stats.activeItems}',
            icon: Icons.check_circle_rounded,
            iconBg: AppConstants.posGreenLight,
            iconColor: AppConstants.posGreen,
            width: cardWidth,
          ),
        ];

        return Wrap(
          spacing: 16,
          runSpacing: 16,
          children: cards,
        );
      },
    );
  }

  Widget _statCard({
    required String title,
    required String value,
    required IconData icon,
    required Color iconBg,
    required Color iconColor,
    double? width,
  }) {
    return Container(
      width: width,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF0F0F0)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x05000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: iconColor, size: 24),
          ),
          const SizedBox(width: 16),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextMedium,
                    letterSpacing: 0.5,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── INVENTORY TABLE CARD ──
  Widget _buildTableCard() {
    final startItem = _products.isEmpty ? 0 : (_currentPage - 1) * _limit + 1;
    final endItem = (_currentPage * _limit) > _totalCount
        ? _totalCount
        : (_currentPage * _limit);

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF0F0F0)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x05000000),
            blurRadius: 10,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          // Table Filter Controls Bar
          Padding(
            padding: const EdgeInsets.all(20),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isNarrow = constraints.maxWidth < 880;
                final isVeryNarrow = constraints.maxWidth < 460;
                final isProductsTab =
                    _activeTab == InventorySectionTab.products;

                final titleSection = InventoryTabToggle(
                  activeTab: _activeTab,
                  productsCount: ProductCatalog.instance.products.length,
                  modifierSetsCount:
                      ProductCatalog.instance.modifierSets.length,
                  modifiersCount: ProductCatalog.instance.modifiers.length,
                  onChanged: (nextTab) {
                    if (_activeTab == nextTab) return;
                    setState(() {
                      _activeTab = nextTab;
                      _currentPage = 1;
                    });
                    _loadDataFromCatalog(page: 1);
                  },
                );

                final categorySection = _buildCategoryDropdownPopup();

                final searchHint = isProductsTab
                    ? 'Search product or SKU...'
                    : _activeTab == InventorySectionTab.modifierSets
                        ? 'Search modifier set...'
                        : 'Search modifier...';

                final searchSection = SizedBox(
                  width: isNarrow ? double.infinity : 240,
                  height: 40,
                  child: TextField(
                    controller: _searchCtrl,
                    style: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    decoration: InputDecoration(
                      hintText: searchHint,
                      hintStyle: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppConstants.posTextLight,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: Color(0xFF9CA3AF),
                      ),
                      filled: true,
                      fillColor: const Color(0xFFF9FAFB),
                      contentPadding: const EdgeInsets.symmetric(vertical: 0),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
                      ),
                    ),
                    onChanged: (val) {
                      _searchQuery = val;
                      _loadDataFromCatalog(page: 1);
                    },
                    onSubmitted: (val) {
                      _searchQuery = val;
                      _loadDataFromCatalog(page: 1);
                    },
                  ),
                );

                if (isVeryNarrow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      titleSection,
                      if (isProductsTab) ...[
                        const SizedBox(height: 10),
                        categorySection,
                      ],
                      const SizedBox(height: 10),
                      searchSection,
                    ],
                  );
                }

                if (isNarrow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      titleSection,
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          if (isProductsTab) ...[
                            categorySection,
                            const SizedBox(width: 12),
                          ],
                          Expanded(child: searchSection),
                        ],
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: titleSection,
                      ),
                    ),
                    if (isProductsTab) ...[
                      const SizedBox(width: 12),
                      categorySection,
                    ],
                    const SizedBox(width: 12),
                    searchSection,
                  ],
                );
              },
            ),
          ),
          const Divider(height: 1, color: Color(0xFFF0F0F0)),

          // Tab Content Area (Products | Modifier Sets | Modifiers)
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            child: _activeTab == InventorySectionTab.modifierSets
                ? _buildModifierSetsTabBody()
                : _activeTab == InventorySectionTab.modifiers
                    ? _buildModifiersTabBody()
                    : Column(
                        key: const ValueKey('tab_products'),
                        children: [
                          // Product List Data Table
                          _products.isEmpty
              ? Container(
                  padding: const EdgeInsets.all(40),
                  child: Column(
                    children: [
                      const Icon(
                        Icons.search_off_rounded,
                        size: 48,
                        color: AppConstants.posTextLight,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'No products found',
                        style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                )
              : _horizontallyScrollable(
                  Table(
                    columnWidths: {
                      0: const FlexColumnWidth(1.8), // Product Name
                      1: const FlexColumnWidth(1.1), // Type
                      2: const FlexColumnWidth(1.1), // Category
                      3: const FlexColumnWidth(0.9), // Price
                      4: const FlexColumnWidth(0.9), // Status
                      if (!_isSubTerminal)
                        5: const FixedColumnWidth(200), // Actions
                    },
                    defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                    children: [
                      TableRow(
                        decoration: const BoxDecoration(
                          color: Color(0xFFFAFAFA),
                        ),
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 14,
                            ),
                            child: _tableHeader('PRODUCT'),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 14,
                            ),
                            child: _tableHeader('TYPE'),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 14,
                            ),
                            child: _tableHeader('CATEGORY'),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 14,
                            ),
                            child: _tableHeader('PRICE'),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 14,
                            ),
                            child: _tableHeader('STATUS'),
                          ),
                          if (!_isSubTerminal)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 14,
                              ),
                              child: _tableHeader(
                                'ACTIONS',
                                textAlign: TextAlign.center,
                              ),
                            ),
                        ],
                      ),
                      for (var product in _products)
                        _buildProductTableRow(product),
                    ],
                  ),
                ),

          // Pagination Footer
          const Divider(height: 1, color: Color(0xFFF0F0F0)),
          Padding(
            padding: const EdgeInsets.all(20),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isNarrow = constraints.maxWidth < 600;
                final textWidget = Text(
                  'Showing $startItem-$endItem of $_totalCount products',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                );

                if (isNarrow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      textWidget,
                      const SizedBox(height: 12),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: _buildPaginationControls(),
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    textWidget,
                    const Spacer(),
                    _buildPaginationControls(),
                  ],
                );
              },
            ),
          ),
                        ],
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildModifierSetsTabBody() {
    final modsById = {
      for (final m in ProductCatalog.instance.modifiers) m.id: m,
    };
    final prodsById = {for (final p in _allAvailableProducts) p.id: p};
    return Column(
      key: const ValueKey('tab_modifier_sets'),
      children: [
        ModifierSetsDataTable(
          modifierSets: _modifierSets,
          modifiersById: modsById,
          productsById: prodsById,
          isSubTerminal: _isSubTerminal,
          onEdit: (ms) => _openModifierSetDrawer(modifierSet: ms),
          onDelete: _confirmDeleteModifierSet,
        ),
        const Divider(height: 1, color: Color(0xFFF0F0F0)),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Text(
                'Showing ${_modifierSets.length} modifier set(s)',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildModifiersTabBody() {
    final setCountByMod = <int, int>{};
    for (final ms in ProductCatalog.instance.modifierSets) {
      for (final mid in ms.modifierIds) {
        setCountByMod[mid] = (setCountByMod[mid] ?? 0) + 1;
      }
    }
    return Column(
      key: const ValueKey('tab_modifiers'),
      children: [
        ModifiersDataTable(
          modifiers: _modifiers,
          setCountByModifierId: setCountByMod,
          isSubTerminal: _isSubTerminal,
          onEdit: (m) => _openModifierDrawer(modifier: m),
          onDelete: _confirmDeleteModifier,
        ),
        const Divider(height: 1, color: Color(0xFFF0F0F0)),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Row(
            children: [
              Text(
                'Showing ${_modifiers.length} modifier(s)',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<ResolvedModifierSet> _assignedModifierSetsForProduct(
    ProductModel product, {
    List<ModifierModel>? catalogMods,
    List<ModifierSetModel>? catalogSets,
  }) {
    final mods = catalogMods ?? ProductCatalog.instance.modifiers;
    final sets = catalogSets ?? ProductCatalog.instance.modifierSets;
    final modsById = {for (final m in mods) m.id: m};
    final useCatalogSets = sets.isNotEmpty || mods.isNotEmpty;
    final matchedSets = useCatalogSets
        ? sets.where((ms) => ms.productIds.contains(product.id)).toList()
        : product.modifierSets.toList();

    matchedSets.sort((a, b) {
      final cmp = a.displayOrder.compareTo(b.displayOrder);
      return cmp != 0 ? cmp : a.id.compareTo(b.id);
    });

    final resolved = <ResolvedModifierSet>[];
    for (final ms in matchedSets) {
      final resolvedMods = <ModifierModel>[];
      if (modsById.isNotEmpty) {
        for (final mid in ms.modifierIds) {
          final m = modsById[mid];
          if (m != null) resolvedMods.add(m);
        }
      }
      if (resolvedMods.isEmpty && ms.inlineModifiers.isNotEmpty) {
        resolvedMods.addAll(ms.inlineModifiers);
      }
      resolved.add(
        ResolvedModifierSet(
          modifierSet: ms,
          modifiers: List<ModifierModel>.unmodifiable(resolvedMods),
        ),
      );
    }
    return resolved;
  }

  String _formatAssignedModifiersSummary(List<ResolvedModifierSet> assignedSets) {
    if (assignedSets.isEmpty) return '';
    final parts = <String>[];
    for (final set in assignedSets) {
      if (set.modifiers.isEmpty) {
        parts.add(set.name);
      } else {
        parts.add('${set.name}: ${set.modifiers.map((m) => m.name).join(', ')}');
      }
    }
    return parts.join(' • ');
  }

  TableRow _buildProductTableRow(ProductModel product) {
    final assignedSets = _assignedModifierSetsForProduct(product);
    final hasAssignedMods = assignedSets.isNotEmpty;
    final assignedSummary = _formatAssignedModifiersSummary(assignedSets);
    final comboItemModSets = product.isCombo
        ? product.comboItems
            .expand((item) => _assignedModifierSetsForProduct(item))
            .toList(growable: false)
        : const <ResolvedModifierSet>[];
    final comboModSummary = _formatAssignedModifiersSummary(comboItemModSets);
    final isModHighlight = product.isModifier || hasAssignedMods;
    final canInspect = product.isModifier || product.isCombo || hasAssignedMods;

    return TableRow(
      decoration: BoxDecoration(
        color: product.isCombo
            ? const Color(0xFFFFFBEB)
            : isModHighlight
                ? const Color(0xFFFAF5FF)
                : Colors.white,
        border: Border(
          bottom: BorderSide(
            color: product.isCombo
                ? const Color(0xFFFDE68A)
                : isModHighlight
                    ? const Color(0xFFE9D5FF)
                    : const Color(0xFFF0F0F0),
            width: product.isCombo || isModHighlight ? 1.2 : 1.0,
          ),
          left: BorderSide(
            color: product.isCombo
                ? const Color(0xFFF59E0B)
                : isModHighlight
                    ? const Color(0xFF8B5CF6)
                    : Colors.transparent,
            width: product.isCombo || isModHighlight ? 4.0 : 0.0,
          ),
        ),
      ),
      children: [
        // Product Info
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 20,
            vertical: 14,
          ),
          child: InkWell(
            onTap: canInspect ? () => _openItemDetailsPopup(product) : null,
            borderRadius: BorderRadius.circular(8),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: product.isCombo
                          ? const Color(0xFFF59E0B)
                          : isModHighlight
                              ? const Color(0xFF8B5CF6)
                              : const Color(0xFFE5E7EB),
                      width: product.isCombo || isModHighlight ? 2.0 : 1.0,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: ProductImage(
                      product: product,
                      fit: BoxFit.cover,
                      fallback: Container(
                        color: product.isCombo
                            ? const Color(0xFFFEF3C7)
                            : isModHighlight
                                ? const Color(0xFFF3E8FF)
                                : const Color(0xFFF3F4F6),
                        alignment: Alignment.center,
                        child: const Icon(
                          Icons.image_outlined,
                          color: Color(0xFF9CA3AF),
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        product.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        softWrap: true,
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          height: 1.25,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      if (product.subtitle != null &&
                          product.subtitle!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            product.subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      if (assignedSummary.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            assignedSummary,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFF6D28D9),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        )
                      else if (product.isCombo && product.comboItems.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            '${product.comboItems.length} items included',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: const Color(0xFFB45309),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        )
                      else if (product.isModifier &&
                          product.modifiers.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            '${product.modifiers.length} options available',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: const Color(0xFF6D28D9),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      if (product.isCombo && comboModSummary.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            comboModSummary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: const Color(0xFF6D28D9),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      if (product.hasVariationOptions)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF3E8FF),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(
                                color: const Color(0xFFD8B4FE),
                              ),
                            ),
                            child: Text(
                              '${product.variations.length} Variations (${formatCurrency(product.minVariationPrice)}${product.minVariationPrice != product.maxVariationPrice ? ' - ${formatCurrency(product.maxVariationPrice)}' : ''})',
                              style: GoogleFonts.inter(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: const Color(0xFF6B21A8),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        ),
                      if (BusinessModuleService.instance.isProductTaxEnabled() &&
                          product.productTaxEnabled)
                        Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Wrap(
                            spacing: 6,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: SettingsService
                                          .instance.productBasedTaxEnabledSync
                                      ? const Color(0xFFECFDF5)
                                      : const Color(0xFFF3F4F6),
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(
                                    color: SettingsService
                                            .instance.productBasedTaxEnabledSync
                                        ? const Color(0xFF6EE7B7)
                                        : const Color(0xFFD1D5DB),
                                  ),
                                ),
                                child: Text(
                                  SettingsService
                                          .instance.productBasedTaxEnabledSync
                                      ? 'Tax: ${product.productTaxBadgeLabel}'
                                      : 'Tax: ${product.productTaxBadgeLabel} (Global Mode)',
                                  style: GoogleFonts.inter(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: SettingsService
                                            .instance.productBasedTaxEnabledSync
                                        ? const Color(0xFF047857)
                                        : const Color(0xFF6B7280),
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        // Product Type Badge
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 18,
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _buildProductTypeBadge(
              product,
              assignedSets: assignedSets,
            ),
          ),
        ),

        // Category
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 18,
          ),
          child: Text(
            product.categoryName ?? 'Uncategorized',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 13,
              color: AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),

        // Price
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 18,
          ),
          child: Text(
            '₹${product.price.toStringAsFixed(2)}',
            style: GoogleFonts.inter(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),

        // Status Tag
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 18,
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 4,
              ),
              decoration: BoxDecoration(
                color: product.isActive
                    ? AppConstants.posGreenLight
                    : const Color(0xFFF3F4F6),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                product.status,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: product.isActive
                      ? AppConstants.posGreen
                      : const Color(0xFF6B7280),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ),
        ),

        // Actions (Availability, Edit & Delete) — hidden on Sub-Terminal
        if (!_isSubTerminal)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 10,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: _buildStockToggle(product)),
                const SizedBox(width: 2),
                _iconAction(
                  icon: Icons.edit_outlined,
                  color: const Color(0xFF3B82F6),
                  tooltip: 'Edit',
                  onPressed: () => _openProductDrawer(product: product),
                ),
                _iconAction(
                  icon: Icons.delete_outline_rounded,
                  color: AppConstants.posRed,
                  tooltip: 'Delete',
                  onPressed: () => _confirmDeleteProduct(product),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildProductTypeBadge(
    ProductModel product, {
    List<ResolvedModifierSet>? assignedSets,
  }) {
    final sets = assignedSets ?? _assignedModifierSetsForProduct(product);
    if (product.isCombo) {
      return InkWell(
        onTap: () => _openItemDetailsPopup(product),
        borderRadius: BorderRadius.circular(8),
        child: Tooltip(
          message: 'Click to view combo items',
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFF59E0B), width: 1.2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.fastfood_rounded,
                  size: 12,
                  color: Color(0xFFD97706),
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    'Combo (${product.comboItems.length})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFFB45309),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else if (sets.isNotEmpty || product.isModifier) {
      final modCount = sets.isNotEmpty
          ? sets.fold<int>(0, (sum, s) => sum + s.modifiers.length)
          : product.modifiers.length;
      final badgeText =
          sets.isNotEmpty ? 'Modifiers ($modCount)' : 'Modifier ($modCount)';
      return InkWell(
        onTap: () => _openItemDetailsPopup(product),
        borderRadius: BorderRadius.circular(8),
        child: Tooltip(
          message: 'Click to view modifier details',
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFF3E8FF),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF8B5CF6), width: 1.2),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.tune_rounded, size: 12, color: Color(0xFF7C3AED)),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    badgeText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF6D28D9),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFFF3F4F6),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFE5E7EB), width: 1.0),
        ),
        child: Text(
          'Normal',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      );
    }
  }

  Widget _buildCategoryDropdownPopup() {
    final isAllSelected = _selectedCategoryFilter == 'All';

    return PopupMenuButton<String>(
      tooltip: 'Filter products by category',
      offset: const Offset(0, 46),
      color: Colors.white,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.16),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 230, maxWidth: 320, maxHeight: 420),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE5E7EB)),
      ),
      onSelected: (String catName) {
        setState(() {
          _selectedCategoryFilter = catName;
          _currentPage = 1;
        });
        _loadDataFromCatalog(page: 1);
      },
      itemBuilder: (context) {
        return [
          PopupMenuItem<String>(
            value: 'All',
            padding: EdgeInsets.zero,
            height: 44,
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: isAllSelected ? AppConstants.posGreenLight : Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: isAllSelected ? AppConstants.posGreenBorder : Colors.transparent,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.apps_rounded,
                    size: 16,
                    color: isAllSelected ? AppConstants.posGreenDark : AppConstants.posTextMedium,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'All Categories',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: isAllSelected ? FontWeight.w700 : FontWeight.w500,
                        color: isAllSelected ? AppConstants.posGreenDark : AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: isAllSelected ? Colors.white : const Color(0xFFF3F4F6),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${_allAvailableProducts.length}',
                      style: GoogleFonts.inter(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  if (isAllSelected) ...[
                    const SizedBox(width: 6),
                    const Icon(Icons.check_rounded, size: 15, color: AppConstants.posGreen),
                  ],
                ],
              ),
            ),
          ),
          const PopupMenuDivider(height: 1),
          for (final cat in _allCategories) ...[
            PopupMenuItem<String>(
              value: cat.name,
              padding: EdgeInsets.zero,
              height: 44,
              child: Builder(
                builder: (ctx) {
                  final isSelected = _selectedCategoryFilter.toLowerCase() == cat.name.toLowerCase();
                  final count = _allAvailableProducts
                      .where((p) =>
                          p.categoryId == cat.id ||
                          (p.categoryName != null &&
                              p.categoryName!.toLowerCase() == cat.name.toLowerCase()))
                      .length;

                  return Container(
                    margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: isSelected ? AppConstants.posGreenLight : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: isSelected ? AppConstants.posGreenBorder : Colors.transparent,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.local_offer_outlined,
                          size: 16,
                          color: isSelected ? AppConstants.posGreenDark : AppConstants.posTextMedium,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            cat.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                              color: isSelected ? AppConstants.posGreenDark : AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: isSelected ? Colors.white : const Color(0xFFF3F4F6),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '$count',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                        if (isSelected) ...[
                          const SizedBox(width: 6),
                          const Icon(Icons.check_rounded, size: 15, color: AppConstants.posGreen),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ];
      },
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: !isAllSelected ? AppConstants.posGreenLight : const Color(0xFFF9FAFB),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: !isAllSelected ? AppConstants.posGreenBorder : const Color(0xFFE5E7EB),
            width: 1.2,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              !isAllSelected ? Icons.local_offer_rounded : Icons.apps_rounded,
              size: 16,
              color: !isAllSelected ? AppConstants.posGreenDark : AppConstants.posTextMedium,
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 140),
              child: Text(
                isAllSelected ? 'All Categories' : _selectedCategoryFilter,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: !isAllSelected ? AppConstants.posGreenDark : AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: !isAllSelected ? AppConstants.posGreenDark : AppConstants.posTextMedium,
            ),
          ],
        ),
      ),
    );
  }

  void _openItemDetailsPopup(ProductModel product) {
    final assignedSets = _assignedModifierSetsForProduct(product);
    if (!product.isCombo && assignedSets.isNotEmpty) {
      final totalMods =
          assignedSets.fold<int>(0, (sum, s) => sum + s.modifiers.length);
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          contentPadding: const EdgeInsets.all(24),
          title: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFFF3E8FF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF8B5CF6), width: 1.2),
                ),
                child: const Icon(
                  Icons.tune_rounded,
                  color: Color(0xFF7C3AED),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      '${assignedSets.length} Modifier ${assignedSets.length == 1 ? 'Set' : 'Sets'} • $totalMods assigned ${totalMods == 1 ? 'modifier' : 'modifiers'}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: const Color(0xFF6D28D9),
                        fontWeight: FontWeight.w600,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'CATEGORY',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            product.categoryName ?? 'General',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'BASE PRICE',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '₹${product.price.toStringAsFixed(2)}',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posGreen,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'STATUS',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            product.status,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: product.status == 'Active'
                                  ? AppConstants.posGreen
                                  : AppConstants.posRed,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'ASSIGNED MODIFIER SETS (${assignedSets.length})',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: assignedSets.length,
                    separatorBuilder: (_, index) => const SizedBox(height: 10),
                    itemBuilder: (context, idx) {
                      final set = assignedSets[idx];
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE9D5FF)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    set.name,
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                                if (!set.modifierSet.isActive)
                                  Container(
                                    margin: const EdgeInsets.only(right: 6),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF3F4F6),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      'Inactive',
                                      style: GoogleFonts.inter(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                        color: const Color(0xFF6B7280),
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF3E8FF),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    set.rulesSummary,
                                    style: GoogleFonts.inter(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      color: const Color(0xFF6D28D9),
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                              ],
                            ),
                            if (set.modifiers.isEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(
                                  'No modifiers assigned to this set.',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              )
                            else ...[
                              const SizedBox(height: 8),
                              for (int mIdx = 0; mIdx < set.modifiers.length; mIdx++)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 4),
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 22,
                                        height: 22,
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF3E8FF),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        alignment: Alignment.center,
                                        child: Text(
                                          '${mIdx + 1}',
                                          style: GoogleFonts.inter(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.w800,
                                            color: const Color(0xFF7C3AED),
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          set.modifiers[mIdx].name,
                                          style: GoogleFonts.inter(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: AppConstants.posTextDark,
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                      ),
                                      if (!set.modifiers[mIdx].isActive)
                                        Container(
                                          margin: const EdgeInsets.only(right: 6),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF3F4F6),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            'Inactive',
                                            style: GoogleFonts.inter(
                                              fontSize: 10,
                                              color: const Color(0xFF6B7280),
                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF0FDF4),
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                            color: const Color(0xFFBBF7D0),
                                          ),
                                        ),
                                        child: Text(
                                          '+ ₹${set.modifiers[mIdx].price.toStringAsFixed(2)}',
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w700,
                                            color: AppConstants.posGreen,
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
                    },
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.info_outline_rounded,
                        size: 15,
                        color: AppConstants.posTextMedium,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'View-only popup. Manage sets under the Modifier Set tab.',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF8B5CF6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              ),
              child: Text(
                'Close',
                style: GoogleFonts.inter(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
      );
    } else if (product.isModifier) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          contentPadding: const EdgeInsets.all(24),
          title: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFFF3E8FF),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFF8B5CF6), width: 1.2),
                ),
                child: const Icon(
                  Icons.tune_rounded,
                  color: Color(0xFF7C3AED),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      'Modifier Product • ${product.modifiers.length} options available',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: const Color(0xFF6D28D9),
                        fontWeight: FontWeight.w600,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Info Summary Row
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'CATEGORY',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            product.categoryName ?? 'General',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'BASE PRICE',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '₹${product.price.toStringAsFixed(2)}',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posGreen,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'STATUS',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            product.status,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: product.status == 'Active'
                                  ? AppConstants.posGreen
                                  : AppConstants.posRed,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'MODIFIER OPTIONS (${product.modifiers.length})',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 6),
                Container(
                  constraints: const BoxConstraints(maxHeight: 240),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                  ),
                  child: product.modifiers.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(16),
                          child: Center(
                            child: Text(
                              'No modifier options created for this product.',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          itemCount: product.modifiers.length,
                          separatorBuilder: (_, index) => const Divider(
                            height: 1,
                            color: Color(0xFFF0F0F0),
                          ),
                          itemBuilder: (context, idx) {
                            final mod = product.modifiers[idx];
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                children: [
                                  Container(
                                    width: 24,
                                    height: 24,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF3E8FF),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      '${idx + 1}',
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: const Color(0xFF7C3AED),
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Text(
                                      mod.name,
                                      style: GoogleFonts.inter(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: AppConstants.posTextDark,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF0FDF4),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: const Color(0xFFBBF7D0),
                                      ),
                                    ),
                                    child: Text(
                                      '+ ₹${mod.price.toStringAsFixed(2)}',
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: AppConstants.posGreen,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.info_outline_rounded,
                        size: 15,
                        color: AppConstants.posTextMedium,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'View-only popup. Use the Edit action in the table to modify options.',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF8B5CF6),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              ),
              child: Text(
                'Close',
                style: GoogleFonts.inter(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
      );
    } else if (product.isCombo) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          contentPadding: const EdgeInsets.all(24),
          title: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFF59E0B), width: 1.2),
                ),
                child: const Icon(
                  Icons.fastfood_rounded,
                  color: Color(0xFFD97706),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      style: GoogleFonts.inter(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      'Combo Bundle • ${product.comboItems.length} bundled items',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: const Color(0xFFB45309),
                        fontWeight: FontWeight.w600,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Info Summary Row
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'CATEGORY',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            product.categoryName ?? 'General',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'COMBO PRICE',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '₹${product.price.toStringAsFixed(2)}',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posGreen,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'STATUS',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            product.status,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: product.status == 'Active'
                                  ? AppConstants.posGreen
                                  : AppConstants.posRed,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'INCLUDED PRODUCTS (${product.comboItems.length})',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 6),
                Container(
                  constraints: const BoxConstraints(maxHeight: 240),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                  ),
                  child: product.comboItems.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(16),
                          child: Center(
                            child: Text(
                              'No sub-items configured for this combo bundle.',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          itemCount: product.comboItems.length,
                          separatorBuilder: (_, index) => const Divider(
                            height: 1,
                            color: Color(0xFFF0F0F0),
                          ),
                          itemBuilder: (context, idx) {
                            final item = product.comboItems[idx];
                            final itemSets = _assignedModifierSetsForProduct(item);
                            final itemModText = _formatAssignedModifiersSummary(itemSets);
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Row(
                                children: [
                                  Container(
                                    width: 24,
                                    height: 24,
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFEF3C7),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    alignment: Alignment.center,
                                    child: Text(
                                      '${idx + 1}',
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: const Color(0xFFB45309),
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.name,
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: AppConstants.posTextDark,
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                        if (itemModText.isNotEmpty)
                                          Padding(
                                            padding: const EdgeInsets.only(top: 2),
                                            child: Text(
                                              itemModText,
                                              style: GoogleFonts.inter(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: const Color(0xFF6D28D9),
                                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (item.price > 0)
                                    Text(
                                      '₹${item.price.toStringAsFixed(2)}',
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        color: AppConstants.posTextMedium,
                                        fontWeight: FontWeight.w500,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.info_outline_rounded,
                        size: 15,
                        color: AppConstants.posTextMedium,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'View-only popup. Use the Edit action in the table to modify combo items.',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFF59E0B),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              ),
              child: Text(
                'Close',
                style: GoogleFonts.inter(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
      );
    }
  }

  Widget _tableHeader(String label, {TextAlign textAlign = TextAlign.left}) {
    return Text(
      label,
      textAlign: textAlign,
      style: GoogleFonts.inter(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: AppConstants.posTextMedium,
        letterSpacing: 0.5,
      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
    );
  }

  Widget _buildPaginationControls() {
    return Row(
      children: [
        IconButton(
          onPressed: _currentPage > 1
              ? () => _loadDataFromCatalog(page: _currentPage - 1)
              : null,
          icon: const Icon(Icons.chevron_left_rounded),
          iconSize: 20,
        ),
        for (int p = 1; p <= _totalPages; p++) ...[
          if (p == 1 ||
              p == _totalPages ||
              (p >= _currentPage - 1 && p <= _currentPage + 1))
            GestureDetector(
              onTap: () => _loadDataFromCatalog(page: p),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 3),
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: p == _currentPage
                      ? AppConstants.posGreen
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: p == _currentPage
                      ? AppConstants.posGreen
                      : const Color(0xFFE5E7EB),
                  ),
                ),
                child: Text(
                  '$p',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: p == _currentPage
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: p == _currentPage
                        ? Colors.white
                        : AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ),
        ],
        IconButton(
          onPressed: _currentPage < _totalPages
              ? () => _loadDataFromCatalog(page: _currentPage + 1)
              : null,
          icon: const Icon(Icons.chevron_right_rounded),
          iconSize: 20,
        ),
      ],
    );
  }

  // ── RIGHT SIDE SLIDE-OUT DRAWER PANEL ──
  Widget _buildRightSideDrawer([double? width]) {
    final effectiveWidth = width ?? (MediaQuery.of(context).size.width * 0.40).clamp(380.0, 620.0);

    if (_drawerMode == _InventoryDrawerMode.modifier) {
      return Container(
        width: effectiveWidth,
        height: double.infinity,
        color: Colors.white,
        child: ModifierDrawerForm(
          formKey: _modifierFormKey,
          isEditing: _editingModifier != null,
          isSaving: _isSavingModifier,
          nameCtrl: _modNameCtrl,
          priceCtrl: _modPriceCtrl,
          status: _modStatus,
          activeInputCtrl: _activeInputCtrl,
          isKeyboardOpen: _isKeyboardOpen,
          onActivateKeyboard: (ctrl, label, {bool isNumeric = false}) =>
              _activateKeyboard(
                controller: ctrl,
                label: label,
                isNumeric: isNumeric,
              ),
          onStatusChanged: (val) => setState(() => _modStatus = val),
          onClose: _closeProductDrawer,
          onSave: _saveModifier,
        ),
      );
    }

    if (_drawerMode == _InventoryDrawerMode.modifierSet) {
      return Container(
        width: effectiveWidth,
        height: double.infinity,
        color: Colors.white,
        child: ModifierSetDrawerForm(
          formKey: _modifierSetFormKey,
          isEditing: _editingModifierSet != null,
          isSaving: _isSavingModifierSet,
          nameCtrl: _setNameCtrl,
          minCtrl: _setMinCtrl,
          maxCtrl: _setMaxCtrl,
          productSearchCtrl: _setProdSearchCtrl,
          modifierSearchCtrl: _setModSearchCtrl,
          status: _setStatus,
          allProducts: _allAvailableProducts,
          allModifiers: ProductCatalog.instance.modifiers,
          selectedProductIds: _setSelectedProductIds,
          selectedModifierIds: _setSelectedModifierIds,
          activeInputCtrl: _activeInputCtrl,
          isKeyboardOpen: _isKeyboardOpen,
          onActivateKeyboard: (ctrl, label, {bool isNumeric = false}) =>
              _activateKeyboard(
                controller: ctrl,
                label: label,
                isNumeric: isNumeric,
              ),
          onStatusChanged: (val) => setState(() => _setStatus = val),
          onToggleProduct: (pid) {
            setState(() {
              if (!_setSelectedProductIds.remove(pid)) {
                _setSelectedProductIds.add(pid);
              }
            });
          },
          onSelectAllNormalProducts: () {
            setState(() {
              for (final p in _allAvailableProducts) {
                if (p.isNormal) _setSelectedProductIds.add(p.id);
              }
            });
          },
          onClearProducts: () =>
              setState(() => _setSelectedProductIds.clear()),
          onToggleModifier: (mid) {
            setState(() {
              if (!_setSelectedModifierIds.remove(mid)) {
                _setSelectedModifierIds.add(mid);
              }
            });
          },
          onClearModifiers: () =>
              setState(() => _setSelectedModifierIds.clear()),
          onSearchQueryChanged: () => setState(() {}),
          onClose: _closeProductDrawer,
          onSave: _saveModifierSet,
        ),
      );
    }

    final isEditing = _editingProduct != null;

    String typeTitle = 'Normal Product';
    Color typeColor = AppConstants.posGreen;
    if (_currentProductType == 'combo') {
      typeTitle = 'Combo Product';
      typeColor = const Color(0xFFF59E0B);
    }

    return Container(
      width: effectiveWidth,
      height: double.infinity,
      color: Colors.white,
      child: Column(
        children: [
          // Drawer Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0))),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: typeColor.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    isEditing ? Icons.edit_rounded : Icons.add_box_rounded,
                    color: typeColor,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        isEditing ? 'Edit $typeTitle' : 'Add $typeTitle',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(height: 2),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: typeColor.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          typeTitle.toUpperCase(),
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: typeColor,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: _closeProductDrawer,
                  icon: const Icon(
                    Icons.close_rounded,
                    color: Color(0xFF6B7280),
                  ),
                ),
              ],
            ),
          ),

          // Drawer Form Body
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Product image — uploaded from device storage
                    ImageUploadField(
                      imageUrl: _productImageUrl,
                      onChanged: (url) =>
                          setState(() => _productImageUrl = url),
                    ),
                    const SizedBox(height: 18),

                    // Product Name (Required)
                    _drawerLabel('Product Name *'),
                    TextFormField(
                      controller: _nameCtrl,
                      keyboardType: TextInputType.none,
                      showCursor: true,
                      onTap: () => _activateKeyboard(
                        controller: _nameCtrl,
                        label: 'Product Name',
                        isNumeric: false,
                      ),
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      decoration: _drawerInputDeco(
                        'e.g. Deluxe Burger Combo',
                        isActive: _activeInputCtrl == _nameCtrl && _isKeyboardOpen,
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) {
                          return 'Product name is required';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 18),

                    // Subtitle / Description
                    _drawerLabel('Subtitle / Collection Name'),
                    TextFormField(
                      controller: _subtitleCtrl,
                      keyboardType: TextInputType.none,
                      showCursor: true,
                      onTap: () => _activateKeyboard(
                        controller: _subtitleCtrl,
                        label: 'Subtitle / Collection Name',
                        isNumeric: false,
                      ),
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      decoration: _drawerInputDeco(
                        'e.g. Premium Artisan Collection',
                        isActive: _activeInputCtrl == _subtitleCtrl && _isKeyboardOpen,
                      ),
                    ),
                    const SizedBox(height: 18),

                    // Category (searchable with on-screen keyboard)
                    _drawerLabel('Category *'),
                    AppDropdown<int>(
                      value: _selectedCategoryId,
                      hint: 'Select category',
                      icon: Icons.category_rounded,
                      searchable: true,
                      searchHint: 'Search categories…',
                      emptyText: 'No category matches',
                      onSearchInputTap: (ctrl, label) {
                        _activateKeyboard(
                          controller: ctrl,
                          label: 'Search Category',
                          isNumeric: false,
                        );
                      },
                      items: _allCategories
                          .map(
                            (cat) => AppDropdownItem<int>(
                              value: cat.id,
                              label: cat.name,
                            ),
                          )
                          .toList(),
                      onChanged: (val) =>
                          setState(() => _selectedCategoryId = val),
                    ),
                    const SizedBox(height: 18),

                    // Base Price
                    _drawerLabel('Base Price (₹) *'),
                    TextFormField(
                      controller: _priceCtrl,
                      keyboardType: TextInputType.none,
                      showCursor: true,
                      onTap: () => _activateKeyboard(
                        controller: _priceCtrl,
                        label: 'Base Price',
                        isNumeric: true,
                      ),
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        color: Colors.black,
                        fontWeight: FontWeight.w600,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      decoration: _drawerInputDeco(
                        '0.00',
                        isActive: _activeInputCtrl == _priceCtrl && _isKeyboardOpen,
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) {
                          return 'Price required';
                        }
                        if (double.tryParse(v.trim()) == null) {
                          return 'Invalid price';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 18),

                    // ── STOCK MANAGEMENT (Tracked vs Unlimited) ──
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _trackStock
                            ? const Color(0xFFEFF6FF)
                            : const Color(0xFFF9FAFB),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _trackStock
                              ? const Color(0xFF93C5FD)
                              : const Color(0xFFE5E7EB),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                _trackStock
                                    ? Icons.inventory_2_rounded
                                    : Icons.all_inclusive_rounded,
                                size: 20,
                                color: _trackStock
                                    ? const Color(0xFF2563EB)
                                    : const Color(0xFF6B7280),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Track Stock Quantity',
                                  style: GoogleFonts.inter(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: const Color(0xFF1F2937),
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                              Switch.adaptive(
                                value: _trackStock,
                                activeThumbColor: AppConstants.posGreen,
                                activeTrackColor: AppConstants.posGreenLight,
                                onChanged: (val) {
                                  setState(() {
                                    _trackStock = val;
                                    if (!val) {
                                      _stockCtrl.clear();
                                    }
                                  });
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _trackStock
                                ? 'Counted stock: quantity will deduct when sold and sync across all terminals.'
                                : 'Stock tracking disabled — product has unlimited / infinite stock.',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: const Color(0xFF6B7280),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          if (_trackStock) ...[
                            const SizedBox(height: 14),
                            _drawerLabel('Available Stock Quantity *'),
                            TextFormField(
                              controller: _stockCtrl,
                              keyboardType: TextInputType.none,
                              showCursor: true,
                              onTap: () => _activateKeyboard(
                                controller: _stockCtrl,
                                label: 'Stock Quantity',
                                isNumeric: true,
                              ),
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                color: Colors.black,
                                fontWeight: FontWeight.w600,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              decoration: _drawerInputDeco(
                                'e.g. 50',
                                isActive: _activeInputCtrl == _stockCtrl &&
                                    _isKeyboardOpen,
                              ),
                              validator: (v) {
                                if (!_trackStock) return null;
                                if (v == null || v.trim().isEmpty) {
                                  return 'Stock quantity required';
                                }
                                final parsed = int.tryParse(v.trim());
                                if (parsed == null || parsed < 0) {
                                  return 'Enter a valid non-negative integer';
                                }
                                return null;
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // ── LABEL PRINTER PER-PRODUCT ENABLE / DISABLE (Default OFF) ──
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: _labelPrinterEnabled
                            ? const Color(0xFFF0FDF4)
                            : const Color(0xFFF9FAFB),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _labelPrinterEnabled
                              ? const Color(0xFF86EFAC)
                              : const Color(0xFFE5E7EB),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                Icons.label_outline_rounded,
                                size: 20,
                                color: _labelPrinterEnabled
                                    ? AppConstants.posGreen
                                    : const Color(0xFF6B7280),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Enable Label',
                                  style: GoogleFonts.inter(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: const Color(0xFF1F2937),
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                              Switch.adaptive(
                                key: const Key('inventory_enable_label_switch'),
                                value: _labelPrinterEnabled,
                                activeThumbColor: AppConstants.posGreen,
                                activeTrackColor: AppConstants.posGreenLight,
                                onChanged: (val) {
                                  setState(() => _labelPrinterEnabled = val);
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _labelPrinterEnabled
                                ? 'Enabled: sticker labels will print for this product when a USB Label Printer is active. Receipt printing is unaffected.'
                                : 'Default OFF: skipped when USB Label Printer is active (still prints on regular receipts).',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: const Color(0xFF6B7280),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),

                    // ── PRODUCT-BASED TAX PER-PRODUCT ENABLE / DISABLE (Only if Business Allowed) ──
                    if (BusinessModuleService.instance.isProductTaxEnabled()) ...[
                      _buildProductBasedTaxSection(),
                      const SizedBox(height: 18),
                    ],

                    // ── SERVING SCHEDULE (Displayed by default below Track Stock) ──
                    _buildServingScheduleSection(),
                    const SizedBox(height: 18),

                    // ── PRODUCT TYPE SPECIFIC SECTIONS ──

                    // IF COMBO PRODUCT
                    if (_currentProductType == 'combo')
                      _buildComboProductSection()
                    else ...[
                      InventoryVariationSection(
                        productId: _editingProduct?.id,
                        hasVariations: _hasVariations,
                        selectedAttrIds: _selectedVarAttrIds,
                        selectedOptionsByAttr: _selectedVarOptionsByAttr,
                        variations: _variationDrafts,
                        defaultPrice:
                            double.tryParse(_priceCtrl.text.trim()) ?? 0.0,
                        defaultTrackStock: _trackStock,
                        defaultStock:
                            int.tryParse(_stockCtrl.text.trim()) ?? 0,
                        onChanged: (hasVar, attrIds, optsMap, vars) {
                          setState(() {
                            _hasVariations = hasVar;
                            _selectedVarAttrIds = attrIds;
                            _selectedVarOptionsByAttr = optsMap;
                            _variationDrafts = vars;
                          });
                        },
                      ),
                      const SizedBox(height: 18),
                    ],

                    // SKU & Brand Row
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _drawerLabel('SKU / Barcode (Optional)'),
                              TextFormField(
                                controller: _skuCtrl,
                                keyboardType: TextInputType.none,
                                showCursor: true,
                                onTap: () => _activateKeyboard(
                                  controller: _skuCtrl,
                                  label: 'SKU / Barcode',
                                  isNumeric: false,
                                ),
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                decoration: _drawerInputDeco(
                                  'CHK-BUR-001',
                                  isActive: _activeInputCtrl == _skuCtrl && _isKeyboardOpen,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _drawerLabel('Brand (Optional)'),
                              TextFormField(
                                controller: _brandCtrl,
                                keyboardType: TextInputType.none,
                                showCursor: true,
                                onTap: () => _activateKeyboard(
                                  controller: _brandCtrl,
                                  label: 'Brand',
                                  isNumeric: false,
                                ),
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                decoration: _drawerInputDeco(
                                  'IQ Pos',
                                  isActive: _activeInputCtrl == _brandCtrl && _isKeyboardOpen,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),

                    // No separate barcode field: the SKU is the barcode. The
                    // note is here rather than under the field so it sits below
                    // the whole row and does not squeeze the two inputs.
                    Text(
                      'The SKU is this product\'s barcode — the printed label '
                      'carries it and a scan reads it back. It must be unique. '
                      'A product with no SKU can still be sold, it just cannot '
                      'be scanned.',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: AppConstants.posTextLight,
                        height: 1.4,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 18),

                    // Status — two options, so no search box.
                    _drawerLabel('Status'),
                    AppDropdown<String>(
                      value: _productStatus,
                      hint: 'Select status',
                      icon: Icons.toggle_on_rounded,
                      items: const [
                        AppDropdownItem(value: 'Active', label: 'Active'),
                        AppDropdownItem(value: 'Inactive', label: 'Inactive'),
                      ],
                      onChanged: (val) => setState(() => _productStatus = val),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Drawer Footer Actions
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Color(0xFFF0F0F0))),
            ),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _closeProductDrawer,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      side: const BorderSide(color: Color(0xFFE5E7EB)),
                    ),
                    child: Text(
                      'Cancel',
                      style: GoogleFonts.inter(color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _isSavingProduct ? null : _saveProduct,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: typeColor,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      elevation: 0,
                    ),
                    child: _isSavingProduct
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(
                            isEditing ? 'Update Product' : 'Save Product',
                            style: GoogleFonts.inter(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildComboProductSection() {
    final query = _comboSearchCtrl.text.trim().toLowerCase();
    final matchingProds = query.isEmpty
        ? <ProductModel>[]
        : _allAvailableProducts.where((p) {
            if (p.id == _editingProduct?.id) return false;
            final matchesName = p.name.toLowerCase().contains(query);
            final matchesSku =
                p.sku != null && p.sku!.toLowerCase().contains(query);
            final matchesCat = p.categoryName != null &&
                p.categoryName!.toLowerCase().contains(query);
            return matchesName || matchesSku || matchesCat;
          }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 32, color: Color(0xFFE5E7EB)),
        Text(
          'Combo Product Items *',
          style: GoogleFonts.inter(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: const Color(0xFFF59E0B),
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 4),
        Text(
          'Search and add products to include in this combo.',
          style: GoogleFonts.inter(
            fontSize: 12,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 14),

        // ── Search Product Field ──
        Text(
          'Search Product to Add',
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: Colors.black,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 6),
        Container(
          decoration: BoxDecoration(
            color: _activeInputCtrl == _comboSearchCtrl && _isKeyboardOpen
                ? const Color(0xFFF0FDF4)
                : const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _activeInputCtrl == _comboSearchCtrl && _isKeyboardOpen
                  ? AppConstants.posGreen
                  : const Color(0xFFE5E7EB),
              width: _activeInputCtrl == _comboSearchCtrl && _isKeyboardOpen
                  ? 1.8
                  : 1.0,
            ),
          ),
          child: TextField(
            controller: _comboSearchCtrl,
            keyboardType: TextInputType.none,
            showCursor: true,
            onTap: () => _activateKeyboard(
              controller: _comboSearchCtrl,
              label: 'Search Combo Product',
              isNumeric: false,
            ),
            onChanged: (_) => setState(() {}),
            style: GoogleFonts.inter(
              fontSize: 13,
              color: Colors.black,
              fontWeight: FontWeight.w600,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'Search product by name or SKU (e.g. Apple)…',
              hintStyle: GoogleFonts.inter(
                fontSize: 13,
                color: AppConstants.posTextLight,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              prefixIcon: const Icon(
                Icons.search_rounded,
                size: 18,
                color: AppConstants.posGreen,
              ),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 36,
                minHeight: 36,
              ),
              suffixIcon: _comboSearchCtrl.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(
                        Icons.clear_rounded,
                        size: 16,
                        color: AppConstants.posTextMedium,
                      ),
                      onPressed: () {
                        setState(() => _comboSearchCtrl.clear());
                      },
                    )
                  : null,
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 11,
              ),
            ),
          ),
        ),

        // ── Search Results Dropdown / Popup ──
        if (query.isNotEmpty) ...[
          const SizedBox(height: 8),
          if (matchingProds.isEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.search_off_rounded,
                    size: 26,
                    color: Color(0xFF9CA3AF),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'No Products Found for "$query"',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Colors.black,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Try searching with a different product name or category',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            )
          else
            Container(
              constraints: const BoxConstraints(maxHeight: 220),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppConstants.posGreen, width: 1.5),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x14000000),
                    blurRadius: 10,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: matchingProds.length,
                separatorBuilder: (_, index) =>
                    const Divider(height: 1, color: Color(0xFFF0F0F0)),
                itemBuilder: (context, idx) {
                  final prod = matchingProds[idx];
                  final isAlreadyAdded = _selectedComboItemIds.contains(prod.id);

                  return ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 2,
                    ),
                    leading: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF3F4F6),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      alignment: Alignment.center,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: ProductImage(
                          product: prod,
                          fit: BoxFit.cover,
                          fallback: const Icon(
                            Icons.image_outlined,
                            size: 16,
                            color: Color(0xFF9CA3AF),
                          ),
                        ),
                      ),
                    ),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            prod.name,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Colors.black,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                        if (prod.isModifier)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF3E8FF),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'Modifier (${prod.modifiers.length})',
                              style: GoogleFonts.inter(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF8B5CF6),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                      ],
                    ),
                    subtitle: Text(
                      '₹${prod.price.toStringAsFixed(2)} • ${prod.categoryName ?? "General"}',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    trailing: isAlreadyAdded
                        ? Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppConstants.posGreenLight,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.check_rounded,
                                  size: 14,
                                  color: AppConstants.posGreen,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Added',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppConstants.posGreen,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ],
                            ),
                          )
                        : ElevatedButton.icon(
                            onPressed: () {
                              setState(() {
                                if (!_selectedComboItemIds.contains(prod.id)) {
                                  _selectedComboItemIds.add(prod.id);
                                }
                                _comboSearchCtrl.clear();
                              });
                            },
                            icon: const Icon(
                              Icons.add_rounded,
                              size: 14,
                              color: Colors.white,
                            ),
                            label: Text(
                              'Add',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppConstants.posGreen,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                          ),
                    onTap: isAlreadyAdded
                        ? null
                        : () {
                            setState(() {
                              if (!_selectedComboItemIds.contains(prod.id)) {
                                _selectedComboItemIds.add(prod.id);
                              }
                              _comboSearchCtrl.clear();
                            });
                          },
                  );
                },
              ),
            ),
        ],

        const SizedBox(height: 18),

        // ── Currently Selected Combo Products List ──
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'SELECTED COMBO ITEMS (${_selectedComboItemIds.length})',
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            if (_selectedComboItemIds.isNotEmpty)
              TextButton(
                onPressed: () => setState(() => _selectedComboItemIds.clear()),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  'Clear All',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posRed,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),

        if (_selectedComboItemIds.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE5E7EB)),
            ),
            alignment: Alignment.center,
            child: Text(
              'No products added to this combo yet.\nSearch and select products using the search field above.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppConstants.posTextMedium,
                height: 1.4,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE5E7EB)),
            ),
            child: Column(
              children: _selectedComboItemIds.map((id) {
                final prod = _allAvailableProducts.firstWhere(
                  (p) => p.id == id,
                  orElse: () => ProductModel(
                    id: id,
                    name: 'Product #$id',
                    price: 0,
                    status: 'Active',
                  ),
                );

                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: Color(0xFFF0F0F0)),
                    ),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: const Color(0xFFF3F4F6),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        alignment: Alignment.center,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: ProductImage(
                            product: prod,
                            fit: BoxFit.cover,
                            fallback: const Icon(
                              Icons.image_outlined,
                              size: 16,
                              color: Color(0xFF9CA3AF),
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
                                Expanded(
                                  child: Text(
                                    prod.name,
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.black,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ),
                                if (prod.isModifier)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF3E8FF),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      'Modifier Product',
                                      style: GoogleFonts.inter(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: const Color(0xFF8B5CF6),
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '₹${prod.price.toStringAsFixed(2)} • ${prod.categoryName ?? "General"}',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            if (prod.isModifier && prod.modifiers.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 4,
                                runSpacing: 2,
                                children: prod.modifiers.map((m) {
                                  return Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF3F4F6),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(
                                        color: const Color(0xFFE5E7EB),
                                      ),
                                    ),
                                    child: Text(
                                      '${m.name}: ₹${m.price.toStringAsFixed(2)}',
                                      style: GoogleFonts.inter(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.black,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ],
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () {
                          setState(() {
                            _selectedComboItemIds.remove(id);
                          });
                        },
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: AppConstants.posRed,
                        ),
                        tooltip: 'Remove from combo',
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
      ],
    );
  }

  Widget _buildProductBasedTaxSection() {
    final globalEnabled = SettingsService.instance.productBasedTaxEnabledSync;
    final rawTaxes = SettingsService.instance.cachedTaxes;
    final rawGroups = SettingsService.instance.cachedTaxGroups;

    final selectableTaxes = rawTaxes
        .where(
          (t) =>
              (t.id ?? 0) > 0 &&
              (t.status != 'Inactive' || t.id == _productTaxId),
        )
        .toList(growable: false);
    final selectableGroups = rawGroups
        .where(
          (g) =>
              g.id > 0 &&
              (g.status != 'Inactive' || g.id == _productTaxGroupId),
        )
        .toList(growable: false);

    TaxGroupModel? selectedGroup;
    if (_productTaxGroupId != null) {
      for (final g in selectableGroups) {
        if (g.id == _productTaxGroupId) {
          selectedGroup = g;
          break;
        }
      }
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _productTaxEnabled
            ? const Color(0xFFF0FDF4)
            : const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: _productTaxEnabled
              ? const Color(0xFF86EFAC)
              : const Color(0xFFE5E7EB),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.percent_rounded,
                size: 20,
                color: _productTaxEnabled
                    ? AppConstants.posGreen
                    : const Color(0xFF6B7280),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Product-Based Tax',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF1F2937),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              Switch.adaptive(
                key: const Key('inventory_enable_product_tax_switch'),
                value: _productTaxEnabled,
                activeThumbColor: AppConstants.posGreen,
                activeTrackColor: AppConstants.posGreenLight,
                onChanged: (val) {
                  setState(() {
                    _productTaxEnabled = val;
                    if (val &&
                        _productTaxType != 'tax' &&
                        _productTaxType != 'tax_group' &&
                        _productTaxType != 'custom') {
                      _productTaxType = 'custom';
                    }
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _productTaxEnabled
                ? 'Enabled: overrides the Global Tax Group / Overall Tax ONLY for this product (never stacked).'
                : 'Disabled (Default): uses your location Global Tax Group or Overall Tax.',
            style: GoogleFonts.inter(
              fontSize: 12,
              color: const Color(0xFF6B7280),
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          if (!globalEnabled) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFFCD34D)),
              ),
              child: Text(
                'Location switch is currently OFF in Settings -> Tax. Saved product tax will apply automatically once turned ON.',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: const Color(0xFF92400E),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
          if (_productTaxEnabled) ...[
            const SizedBox(height: 14),
            _drawerLabel('Tax Configuration Type *'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: Text(
                    'Custom %',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  selected: _productTaxType == 'custom',
                  selectedColor: AppConstants.posGreenLight,
                  onSelected: (_) {
                    setState(() {
                      _productTaxType = 'custom';
                      _productTaxId = null;
                      _productTaxGroupId = null;
                    });
                  },
                ),
                ChoiceChip(
                  label: Text(
                    'Existing Tax',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  selected: _productTaxType == 'tax',
                  selectedColor: AppConstants.posGreenLight,
                  onSelected: (_) {
                    setState(() {
                      _productTaxType = 'tax';
                      _productTaxGroupId = null;
                      if (_productTaxId == null && selectableTaxes.isNotEmpty) {
                        _productTaxId = selectableTaxes.first.id;
                      }
                    });
                  },
                ),
                ChoiceChip(
                  label: Text(
                    'Tax Group',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  selected: _productTaxType == 'tax_group',
                  selectedColor: AppConstants.posGreenLight,
                  onSelected: (_) {
                    setState(() {
                      _productTaxType = 'tax_group';
                      _productTaxId = null;
                      if (_productTaxGroupId == null &&
                          selectableGroups.isNotEmpty) {
                        _productTaxGroupId = selectableGroups.first.id;
                      }
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_productTaxType == 'custom') ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 3,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _drawerLabel('Tax Name (Optional)'),
                        TextFormField(
                          controller: _productTaxNameCtrl,
                          keyboardType: TextInputType.none,
                          showCursor: true,
                          onTap: () => _activateKeyboard(
                            controller: _productTaxNameCtrl,
                            label: 'Product Tax Name',
                            isNumeric: false,
                          ),
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          decoration: _drawerInputDeco(
                            'e.g. Beverage Tax / Exempt',
                            isActive: _activeInputCtrl == _productTaxNameCtrl &&
                                _isKeyboardOpen,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _drawerLabel('Percentage (%) *'),
                        TextFormField(
                          controller: _productTaxPctCtrl,
                          keyboardType: TextInputType.none,
                          showCursor: true,
                          onTap: () => _activateKeyboard(
                            controller: _productTaxPctCtrl,
                            label: 'Product Tax %',
                            isNumeric: true,
                          ),
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            color: AppConstants.posTextDark,
                            fontWeight: FontWeight.w600,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          decoration: _drawerInputDeco(
                            'e.g. 5 or 0',
                            isActive: _activeInputCtrl == _productTaxPctCtrl &&
                                _isKeyboardOpen,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Enter 0 for tax-exempt items (0%).',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: const Color(0xFF6B7280),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ] else if (_productTaxType == 'tax') ...[
              _drawerLabel('Select Tax *'),
              if (selectableTaxes.isEmpty)
                Text(
                  'No active Taxes found locally. Create Taxes in Web Admin and run Settings Sync.',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: const Color(0xFFB45309),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                )
              else
                DropdownButtonFormField<int?>(
                  value: selectableTaxes.any((t) => t.id == _productTaxId)
                      ? _productTaxId
                      : null,
                  isExpanded: true,
                  decoration: _drawerInputDeco('Choose tax...'),
                  items: selectableTaxes
                      .map(
                        (t) => DropdownMenuItem<int?>(
                          value: t.id,
                          child: Text(
                            '${t.name} (${formatTaxPercentLabel(t.percentage)}%)',
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(fontSize: 13.5).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (val) => setState(() => _productTaxId = val),
                ),
            ] else ...[
              _drawerLabel('Select Tax Group *'),
              if (selectableGroups.isEmpty)
                Text(
                  'No active Tax Groups found locally. Create Tax Groups in Web Admin and run Settings Sync.',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: const Color(0xFFB45309),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                )
              else ...[
                DropdownButtonFormField<int?>(
                  value: selectableGroups.any((g) => g.id == _productTaxGroupId)
                      ? _productTaxGroupId
                      : null,
                  isExpanded: true,
                  decoration: _drawerInputDeco('Choose tax group...'),
                  items: selectableGroups
                      .map(
                        (g) => DropdownMenuItem<int?>(
                          value: g.id,
                          child: Text(
                            '${g.name} (${formatTaxPercentLabel(g.totalPercentage)}%)',
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(fontSize: 13.5).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (val) => setState(() => _productTaxGroupId = val),
                ),
                if (selectedGroup != null && selectedGroup.taxes.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Components: ${selectedGroup.taxes.map((t) => '${t.name} ${formatTaxPercentLabel(t.percentage)}%').join(' + ')}',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      color: const Color(0xFF047857),
                      fontWeight: FontWeight.w500,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ],
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildServingScheduleSection() {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final hasSchedule =
        _servingStartDate != null ||
        _servingEndDate != null ||
        _servingStartTime != null ||
        _servingEndTime != null ||
        _servingDays != null ||
        _servingSequenceCtrl.text.trim().isNotEmpty;
    final selectedDays = ServingScheduleHelper.normalizeDaysList(_servingDays);
    final daysSummary = selectedDays.isEmpty
        ? null
        : (selectedDays.length == 7
              ? 'All Days'
              : selectedDays.join(', '));

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: hasSchedule ? const Color(0xFFF0FDF4) : const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasSchedule
              ? AppConstants.posGreen
              : const Color(0xFFE5E7EB),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.schedule_rounded,
                size: 20,
                color: hasSchedule
                    ? AppConstants.posGreenDark
                    : const Color(0xFF6B7280),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Serving Schedule',
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1F2937),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      'Optional date, time, weekday window & menu order',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: const Color(0xFF6B7280),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                key: const ValueKey('serving_schedule_remove_btn'),
                onPressed: _clearServingSchedule,
                icon: const Icon(Icons.delete_outline_rounded, size: 15),
                label: const Text('Remove'),
                style: OutlinedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: AppConstants.posRed,
                  side: const BorderSide(color: Color(0xFFFCA5A5)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Row 1: Start Date & End Date
          Row(
            children: [
              Expanded(
                child: _buildSchedulePickerField(
                  fieldKey: const ValueKey('serving_start_date_field'),
                  label: 'Start Date',
                  valueText: _servingStartDate != null
                      ? ServingScheduleHelper.formatDisplayDate(_servingStartDate)
                      : null,
                  hintText: 'Select date',
                  icon: Icons.calendar_today_rounded,
                  isActive:
                      _activeScheduleSelector == _ScheduleSelectorMode.startDate,
                  onTap: () => _activateScheduleSelector(
                    _ScheduleSelectorMode.startDate,
                    screenWidth: screenWidth,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildSchedulePickerField(
                  fieldKey: const ValueKey('serving_end_date_field'),
                  label: 'End Date',
                  valueText: _servingEndDate != null
                      ? ServingScheduleHelper.formatDisplayDate(_servingEndDate)
                      : null,
                  hintText: 'Select date',
                  icon: Icons.event_rounded,
                  isActive:
                      _activeScheduleSelector == _ScheduleSelectorMode.endDate,
                  onTap: () => _activateScheduleSelector(
                    _ScheduleSelectorMode.endDate,
                    screenWidth: screenWidth,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Row 2: Start Time & End Time
          Row(
            children: [
              Expanded(
                child: _buildSchedulePickerField(
                  fieldKey: const ValueKey('serving_start_time_field'),
                  label: 'Start Time',
                  valueText: _servingStartTime != null
                      ? ServingScheduleHelper.formatDisplayTime(_servingStartTime)
                      : null,
                  hintText: 'Select time',
                  icon: Icons.access_time_rounded,
                  isActive:
                      _activeScheduleSelector == _ScheduleSelectorMode.startTime,
                  onTap: () => _activateScheduleSelector(
                    _ScheduleSelectorMode.startTime,
                    screenWidth: screenWidth,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _buildSchedulePickerField(
                  fieldKey: const ValueKey('serving_end_time_field'),
                  label: 'End Time',
                  valueText: _servingEndTime != null
                      ? ServingScheduleHelper.formatDisplayTime(_servingEndTime)
                      : null,
                  hintText: 'Select time',
                  icon: Icons.av_timer_rounded,
                  isActive:
                      _activeScheduleSelector == _ScheduleSelectorMode.endTime,
                  onTap: () => _activateScheduleSelector(
                    _ScheduleSelectorMode.endTime,
                    screenWidth: screenWidth,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Row 3: Serving Days & Sequence
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 3,
                child: _buildSchedulePickerField(
                  fieldKey: const ValueKey('serving_days_field'),
                  label: 'Serving Days',
                  valueText: daysSummary,
                  hintText: 'Select days',
                  icon: Icons.date_range_rounded,
                  isActive:
                      _activeScheduleSelector == _ScheduleSelectorMode.days,
                  onTap: () => _activateScheduleSelector(
                    _ScheduleSelectorMode.days,
                    screenWidth: screenWidth,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _drawerLabel('Sequence'),
                    TextFormField(
                      key: const ValueKey('serving_sequence_field'),
                      controller: _servingSequenceCtrl,
                      keyboardType: TextInputType.none,
                      showCursor: true,
                      onTap: () => _activateKeyboard(
                        controller: _servingSequenceCtrl,
                        label: 'Serving Sequence',
                        isNumeric: true,
                      ),
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        color: const Color(0xFF111827),
                        fontWeight: FontWeight.w600,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      decoration: _drawerInputDeco(
                        'e.g. 1',
                        isActive:
                            _activeInputCtrl == _servingSequenceCtrl &&
                            _isKeyboardOpen,
                      ).copyWith(
                        fillColor:
                            (_activeInputCtrl == _servingSequenceCtrl &&
                                _isKeyboardOpen)
                            ? const Color(0xFFF0FDF4)
                            : Colors.white,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return null;
                        final parsed = int.tryParse(v.trim());
                        if (parsed == null || parsed < 0) {
                          return 'Enter 0 or positive number';
                        }
                        return null;
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSchedulePickerField({
    required Key fieldKey,
    required String label,
    required String? valueText,
    required String hintText,
    required IconData icon,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    final hasValue = valueText != null && valueText.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _drawerLabel(label),
        Material(
          color: Colors.transparent,
          child: InkWell(
            key: fieldKey,
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: isActive ? const Color(0xFFF0FDF4) : Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isActive
                      ? AppConstants.posGreen
                      : const Color(0xFFD1D5DB),
                  width: isActive ? 1.8 : 1.0,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 16,
                    color: isActive || hasValue
                        ? AppConstants.posGreenDark
                        : const Color(0xFF6B7280),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      hasValue ? valueText : hintText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight:
                            hasValue ? FontWeight.w600 : FontWeight.w400,
                        color: hasValue
                            ? const Color(0xFF111827)
                            : const Color(0xFF9CA3AF),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _drawerLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: GoogleFonts.inter(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppConstants.posTextDark,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  InputDecoration _drawerInputDeco(String hint, {bool isActive = false}) {
    return InputDecoration(
      hintText: hint,
      hintStyle: GoogleFonts.inter(
        fontSize: 13,
        color: AppConstants.posTextLight,
      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      filled: true,
      fillColor: isActive ? const Color(0xFFF0FDF4) : const Color(0xFFF9FAFB),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(
          color: isActive ? AppConstants.posGreen : const Color(0xFFE5E7EB),
          width: isActive ? 1.5 : 1.0,
        ),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(
          color: isActive ? AppConstants.posGreen : const Color(0xFFE5E7EB),
          width: isActive ? 1.5 : 1.0,
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: AppConstants.posGreen, width: 1.8),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    );
  }
}

class _FormFieldItem {
  final TextEditingController controller;
  final String label;
  final bool isNumeric;

  const _FormFieldItem({
    required this.controller,
    required this.label,
    this.isNumeric = false,
  });
}
