import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_constants.dart';
import '../models/category_model.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../models/stock_record_model.dart';
import '../state/product_catalog.dart';
import '../state/stock_store.dart';
import '../utils/currency.dart';
import '../widgets/custom_on_screen_keyboard.dart';
import '../widgets/product_image.dart';
import '../widgets/stock_analytics_view.dart';
import '../widgets/stock_update_dialog.dart';

enum StockViewMode {
  analytics, // Left: Summary / Analytics view
  grid,      // Right: Stock Items / Products grid view
}

enum ProductDisplayMode {
  grid, // Grid view of products
  list, // List / table view of products
}

enum StockSortOption {
  highToLow, // Highest stock quantity first
  lowToHigh, // Lowest stock quantity first
}

/// Stock Management screen displaying product inventory in a grid,
/// summary statistics, status/category popup filters, and stock update popups.
/// Features a 2-button toggle between Analytics/Summary view (Left)
/// and Stock Items Grid view (Right).
/// All product information is read directly from SQLite without product API calls.
class StockManagementScreen extends StatefulWidget {
  final StockViewMode initialViewMode;

  const StockManagementScreen({
    super.key,
    this.initialViewMode = StockViewMode.analytics,
  });

  @override
  State<StockManagementScreen> createState() => _StockManagementScreenState();
}

class _StockManagementScreenState extends State<StockManagementScreen> {
  late StockViewMode _viewMode;
  ProductDisplayMode _displayMode = ProductDisplayMode.grid;
  StockSortOption _sortOption = StockSortOption.highToLow;
  static const String _prefProductDisplayMode = 'stock_product_display_mode';
  static const String _prefStockSortOption = 'stock_product_sort_option';

  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  bool _showKeyboard = false;

  String _selectedCategory = 'All';
  String _selectedStatus = 'All';
  int _currentPage = 1;
  static const int _pageSize = 40;
  static const int _lowStockLimit = 10;

  @override
  void initState() {
    super.initState();
    _viewMode = widget.initialViewMode;
    _loadDisplayModePreference();
    _searchController.addListener(_onSearchQueryChanged);
    ProductCatalog.instance.addListener(_onCatalogChanged);
    StockStore.instance.addListener(_onCatalogChanged);
    // Load local catalog & central `stocks` from SQLite, then refresh `/api/stocks`.
    ProductCatalog.instance.ensureLoaded();
    StockStore.instance.loadFromSqlite();
    unawaited(StockStore.instance.refreshFromServer());
  }

  Future<void> _loadDisplayModePreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedMode = prefs.getString(_prefProductDisplayMode);
      final savedSort = prefs.getString(_prefStockSortOption);
      if (mounted) {
        setState(() {
          if (savedMode != null) {
            _displayMode = savedMode == 'list'
                ? ProductDisplayMode.list
                : ProductDisplayMode.grid;
          }
          if (savedSort != null) {
            _sortOption = savedSort == 'lowToHigh'
                ? StockSortOption.lowToHigh
                : StockSortOption.highToLow;
          }
        });
      }
    } catch (e) {
      debugPrint('Failed to load stock display/sort pref: $e');
    }
  }

  Future<void> _setDisplayMode(ProductDisplayMode mode) async {
    if (_displayMode == mode) return;
    setState(() {
      _displayMode = mode;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefProductDisplayMode,
        mode == ProductDisplayMode.list ? 'list' : 'grid',
      );
    } catch (e) {
      debugPrint('Failed to save stock display mode pref: $e');
    }
  }

  Future<void> _setSortOption(StockSortOption option) async {
    if (_sortOption == option) return;
    setState(() {
      _sortOption = option;
      _currentPage = 1;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefStockSortOption,
        option == StockSortOption.lowToHigh ? 'lowToHigh' : 'highToLow',
      );
    } catch (e) {
      debugPrint('Failed to save stock sort option pref: $e');
    }
  }

  @override
  void dispose() {
    ProductCatalog.instance.removeListener(_onCatalogChanged);
    StockStore.instance.removeListener(_onCatalogChanged);
    _searchController.removeListener(_onSearchQueryChanged);
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _onCatalogChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  static String getItemStatus(StockCatalogItem item) {
    final isManuallyOutOfStock =
        item.isManuallyOutOfStock || item.stockStatus == 'OutOfStock';
    if (!item.trackStock) {
      return isManuallyOutOfStock ? 'Out of Stock' : 'Untrackable';
    }
    final stock = item.stock ?? 0;
    if (isManuallyOutOfStock || !item.hasStockRecord || stock <= 0) {
      return 'Out of Stock';
    }
    if (stock <= _lowStockLimit) return 'Low Stock';
    return 'In Stock';
  }

  void _onSearchQueryChanged() {
    if (mounted) {
      setState(() {
        _currentPage = 1;
      });
    }
  }

  void _refresh() {
    setState(() {
      _currentPage = 1;
      if (_showKeyboard) {
        _showKeyboard = false;
        _searchFocusNode.unfocus();
      }
      // Refresh both cached product catalog metadata and centralized `stocks`.
      ProductCatalog.instance.ensureLoaded();
      unawaited(StockStore.instance.refreshFromServer());
    });
  }

  void _openStockModal(ProductModel product) {
    final stock = StockStore.instance.stockFor(product.id) ?? product.stock;
    _openStockModalInternal(
      product,
      initialStock: stock,
      trackStockOverride: product.trackStock,
      initialAvailabilityStatus: product.stockStatus,
    );
  }

  void _openStockItemModal(StockCatalogItem item) {
    _openStockModalInternal(
      item.product,
      initialVariation: item.variation,
      initialStock: item.stock,
      trackStockOverride: item.trackStock,
      initialAvailabilityStatus: item.availabilityStatus,
    );
  }

  void _openStockModalInternal(
    ProductModel product, {
    ProductVariationModel? initialVariation,
    int? initialStock,
    bool? trackStockOverride,
    String? initialAvailabilityStatus,
  }) {
    if (_showKeyboard) {
      setState(() => _showKeyboard = false);
      _searchFocusNode.unfocus();
    }
    StockUpdateDialog.show(
      context,
      product,
      initialVariation: initialVariation,
      initialStock: initialStock,
      trackStockOverride: trackStockOverride,
      initialAvailabilityStatus: initialAvailabilityStatus,
      showAvailabilityToggle: _viewMode == StockViewMode.grid,
      onUpdated: () {
        if (mounted) setState(() {});
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final allProducts = ProductCatalog.instance.products;
    final categories = ProductCatalog.instance.categories;
    final allItems = StockStore.instance.buildCatalogItems(allProducts);

    // Summary calculations covering both stock quantity and Availability status
    final trackedItems = allItems.where((item) => item.trackStock).toList();
    final untrackedCount = allItems.where((i) => getItemStatus(i) == 'Untrackable').length;
    final inStockCount = allItems.where((i) => getItemStatus(i) == 'In Stock').length;
    final lowStockCount = allItems.where((i) => getItemStatus(i) == 'Low Stock').length;
    final outStockCount = allItems.where((i) => getItemStatus(i) == 'Out of Stock').length;

    // Filter items for grid/list view (matching product name, variation label, SKU, or barcode)
    final query = _searchController.text.trim().toLowerCase();
    final filtered = allItems.where((item) {
      if (query.isNotEmpty) {
        final nameMatch = item.product.name.toLowerCase().contains(query);
        final varMatch = item.variationLabel.toLowerCase().contains(query);
        final skuMatch = (item.sku ?? '').toLowerCase().contains(query);
        final barcodeMatch = (item.barcode ?? '').toLowerCase().contains(query);
        if (!nameMatch && !varMatch && !skuMatch && !barcodeMatch) {
          return false;
        }
      }
      if (_selectedCategory != 'All' &&
          item.product.categoryName != _selectedCategory) {
        return false;
      }
      if (_selectedStatus != 'All' && getItemStatus(item) != _selectedStatus) {
        return false;
      }
      return true;
    }).toList();

    // Sort tracked items by `stocks` quantity, followed by untrackable items.
    filtered.sort((a, b) {
      if (a.trackStock && b.trackStock) {
        final stockA = a.stock ?? 0;
        final stockB = b.stock ?? 0;
        final cmp = _sortOption == StockSortOption.highToLow
            ? stockB.compareTo(stockA)
            : stockA.compareTo(stockB);
        if (cmp != 0) return cmp;
        return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      } else if (a.trackStock && !b.trackStock) {
        return -1;
      } else if (!a.trackStock && b.trackStock) {
        return 1;
      } else {
        return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
      }
    });

    // Pagination calculations
    final totalPages = max(1, (filtered.length / _pageSize).ceil());
    if (_currentPage > totalPages) {
      _currentPage = totalPages;
    }
    final startIndex = (_currentPage - 1) * _pageSize;
    final pagedItems = filtered.skip(startIndex).take(_pageSize).toList();

    return Scaffold(
      backgroundColor: AppConstants.posBackground,
      body: SafeArea(
        child: Stack(
          children: [
            // ── Main Scrollable Page Content ───────────────────
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () {
                  if (_showKeyboard) {
                    setState(() => _showKeyboard = false);
                    _searchFocusNode.unfocus();
                  }
                },
                child: SingleChildScrollView(
                  padding: EdgeInsets.only(
                    left: 16,
                    right: 16,
                    top: 14,
                    bottom: _showKeyboard ? 380 : 24,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1500),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 1. Top Header with Title & 2-Button Mode Toggle
                          _buildHeaderBar(),
                          const SizedBox(height: 16),

                          // 2. View Mode Content:
                          // Left Toggle: Summary / Analytics Dashboard
                          // Right Toggle: Existing Stock Items Grid & Filters
                          if (_viewMode == StockViewMode.analytics)
                            StockAnalyticsView(
                              products: allProducts,
                              categories: categories,
                              stockItems: allItems,
                              onProductTap: _openStockModal,
                              onStockItemTap: _openStockItemModal,
                              onViewAllStock: () {
                                setState(() => _viewMode = StockViewMode.grid);
                              },
                            )
                          else ...[
                            // Summary Cards
                            _buildSummaryCards(
                              totalTracked: trackedItems.length,
                              inStock: inStockCount,
                              lowStock: lowStockCount,
                              outStock: outStockCount,
                              untracked: untrackedCount,
                            ),
                            const SizedBox(height: 14),

                            // Search & Dropdown Popup Filters Bar
                            _buildFiltersBar(categories: categories),
                            const SizedBox(height: 14),

                            // Product Grid or List View
                            if (filtered.isEmpty)
                              _buildEmptyState()
                            else if (_displayMode == ProductDisplayMode.list)
                              _buildProductList(pagedItems)
                            else
                              _buildProductGrid(pagedItems),

                            const SizedBox(height: 14),

                            // Pagination
                            _buildPagination(
                              totalFiltered: filtered.length,
                              startIndex: startIndex,
                              totalPages: totalPages,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // ── On-Screen Common Keyboard (Bottom-Center, 5% Margin) ──
            if (_showKeyboard)
              Positioned(
                left: 16,
                right: 16,
                bottom: MediaQuery.of(context).size.height * 0.05,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: 780,
                      maxHeight: 400,
                    ),
                    child: Material(
                      elevation: 16,
                      shadowColor: Colors.black26,
                      borderRadius: BorderRadius.circular(16),
                      color: Colors.white,
                      clipBehavior: Clip.antiAlias,
                      child: CustomOnScreenKeyboard(
                        controller: _searchController,
                        fieldLabel: 'Product Search',
                        isNumeric: false,
                        keyHeight: 44.0,
                        onClose: () {
                          setState(() => _showKeyboard = false);
                          _searchFocusNode.unfocus();
                        },
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ── Top Header Bar with Mode Toggle ────────────────────────

  Widget _buildHeaderBar() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 750;

        final titleWidget = Row(
          children: [
            const Icon(Icons.inventory_2_rounded, size: 28, color: AppConstants.posGreen),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _viewMode == StockViewMode.analytics
                    ? 'Stock Management - Analytics'
                    : 'Stock Management - Products',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );

        final controlsWidget = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 2-Button Toggle (Left: Summary / Analytics, Right: Stock Items Grid)
            _buildViewToggle(),
          ],
        );

        if (isNarrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              titleWidget,
              const SizedBox(height: 12),
              controlsWidget,
            ],
          );
        }

        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(child: titleWidget),
            const SizedBox(width: 8),
            controlsWidget,
          ],
        );
      },
    );
  }

  Widget _buildViewToggle() {
    const double indicatorWidth = 130.0;
    const double indicatorHeight = 36.0;
    const double totalWidth = indicatorWidth * 2; // 260.0

    final isAnalytics = _viewMode == StockViewMode.analytics;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppConstants.posBorderMedium),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.04),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.all(3),
      child: SizedBox(
        width: totalWidth,
        height: indicatorHeight,
        child: Stack(
          children: [
            // 1. Sliding Toggle Indicator (Left to Right / Right to Left)
            AnimatedPositioned(
              key: const ValueKey('stock_view_toggle_indicator'),
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeInOutCubic,
              left: isAnalytics ? 0.0 : indicatorWidth,
              top: 0.0,
              bottom: 0.0,
              width: indicatorWidth,
              child: Container(
                decoration: BoxDecoration(
                  color: AppConstants.posGreen,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: const [
                    BoxShadow(
                      color: Color.fromRGBO(61, 184, 58, 0.25),
                      blurRadius: 5,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
            // 2. Foreground Toggle Buttons
            Row(
              children: [
                // Left Toggle: Summary / Analytics View
                Expanded(
                  child: _buildToggleSegmentButton(
                    title: 'Summary',
                    icon: Icons.bar_chart_rounded,
                    isActive: isAnalytics,
                    onTap: () {
                      if (_showKeyboard) {
                        setState(() => _showKeyboard = false);
                        _searchFocusNode.unfocus();
                      }
                      if (_viewMode != StockViewMode.analytics) {
                        setState(() => _viewMode = StockViewMode.analytics);
                      }
                    },
                  ),
                ),
                // Right Toggle: Stock Items Grid View
                Expanded(
                  child: _buildToggleSegmentButton(
                    title: 'Stock Items',
                    icon: Icons.grid_view_rounded,
                    isActive: !isAnalytics,
                    onTap: () {
                      if (_viewMode != StockViewMode.grid) {
                        setState(() => _viewMode = StockViewMode.grid);
                      }
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToggleSegmentButton({
    required String title,
    required IconData icon,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TweenAnimationBuilder<Color?>(
                    duration: const Duration(milliseconds: 200),
                    tween: ColorTween(
                      end: isActive ? Colors.white : AppConstants.posTextMedium,
                    ),
                    builder: (_, color, child) => Icon(
                      icon,
                      size: 16,
                      color: color,
                    ),
                  ),
                  const SizedBox(width: 6),
                  AnimatedDefaultTextStyle(
                    duration: const Duration(milliseconds: 200),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                      color: isActive ? Colors.white : AppConstants.posTextDark,
                    ),
                    child: Text(title),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Grid View Components ───────────────────────────────────

  Widget _buildSummaryCards({
    required int totalTracked,
    required int inStock,
    required int lowStock,
    required int outStock,
    required int untracked,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 950;
        final cardWidth = isCompact
            ? (constraints.maxWidth - 12) / 2
            : (constraints.maxWidth - 48) / 5;

        final cards = [
          _buildSummaryCard(
            title: 'Total Products',
            count: totalTracked,
            icon: Icons.inventory_2_outlined,
            iconColor: AppConstants.posGreen,
            iconBg: AppConstants.posGreenLight,
            width: cardWidth,
          ),
          _buildSummaryCard(
            title: 'In Stock',
            count: inStock,
            icon: Icons.check_circle_outline_rounded,
            iconColor: const Color(0xFF149B70),
            iconBg: const Color(0xFFD9F6E9),
            width: cardWidth,
          ),
          _buildSummaryCard(
            title: 'Low Stock',
            count: lowStock,
            icon: Icons.warning_amber_rounded,
            iconColor: const Color(0xFFFF8700),
            iconBg: const Color(0xFFFFEAD6),
            width: cardWidth,
          ),
          _buildSummaryCard(
            title: 'Out of Stock',
            count: outStock,
            icon: Icons.error_outline_rounded,
            iconColor: const Color(0xFFE83C4A),
            iconBg: const Color(0xFFFFE1E5),
            width: cardWidth,
          ),
          _buildSummaryCard(
            title: 'Untrackable',
            count: untracked,
            icon: Icons.all_inclusive_rounded,
            iconColor: AppConstants.posTextMedium,
            iconBg: const Color(0xFFF0F1F5),
            width: cardWidth,
          ),
        ];

        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: cards,
        );
      },
    );
  }

  Widget _buildSummaryCard({
    required String title,
    required int count,
    required IconData icon,
    required Color iconColor,
    required Color iconBg,
    required double width,
  }) {
    return Container(
      width: width,
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppConstants.posBorderMedium),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.03),
            blurRadius: 5,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: iconBg,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              color: iconColor,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppConstants.posTextMedium,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  '$count',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: AppConstants.posTextDark,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFiltersBar({required List<CategoryModel> categories}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 750;

        final categoryNames = categories.map((c) => c.name).toSet().toList();

        // 4. Product Search Input - Clean POS Styling with green search icon and neatly aligned placeholder
        final searchBox = Container(
          height: 40,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _showKeyboard ? AppConstants.posGreen : AppConstants.posBorderMedium,
              width: _showKeyboard ? 1.5 : 1.0,
            ),
            boxShadow: const [
              BoxShadow(
                color: Color.fromRGBO(0, 0, 0, 0.03),
                blurRadius: 4,
                offset: Offset(0, 1),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const Icon(
                Icons.search_rounded,
                size: 20,
                color: AppConstants.posGreen,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _searchController,
                  focusNode: _searchFocusNode,
                  keyboardType: TextInputType.none,
                  showCursor: true,
                  cursorColor: AppConstants.posGreen,
                  textAlignVertical: TextAlignVertical.center,
                  onTap: () {
                    setState(() => _showKeyboard = true);
                  },
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppConstants.posTextDark,
                    fontWeight: FontWeight.w500,
                    height: 1.25,
                  ),
                  decoration: const InputDecoration(
                    hintText: 'Search product name...',
                    hintStyle: TextStyle(
                      color: AppConstants.posTextLight,
                      fontSize: 13,
                      fontWeight: FontWeight.normal,
                      height: 1.25,
                    ),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    fillColor: Colors.transparent,
                    isDense: true,
                    isCollapsed: true,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
              if (_searchController.text.isNotEmpty)
                InkWell(
                  onTap: () {
                    setState(() {
                      _searchController.clear();
                      _currentPage = 1;
                    });
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    margin: const EdgeInsets.only(left: 4),
                    decoration: BoxDecoration(
                      color: AppConstants.posBackground,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: AppConstants.posBorderMedium),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.close_rounded, size: 14, color: AppConstants.posTextDark),
                        SizedBox(width: 4),
                        Text(
                          'Clear',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posTextDark,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );

        // 6. Category Dropdown Popup Filter
        final categoryPopup = PopupMenuButton<String>(
          tooltip: 'Filter by category',
          offset: const Offset(0, 46),
          color: Colors.white,
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.16),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 200, maxWidth: 280, maxHeight: 380),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: AppConstants.posBorderMedium),
          ),
          onSelected: (val) {
            setState(() {
              _selectedCategory = val;
              _currentPage = 1;
              _showKeyboard = false;
            });
          },
          itemBuilder: (context) => [
            _buildFilterPopupItem(
              value: 'All',
              label: 'All Categories',
              icon: Icons.apps_rounded,
              isActive: _selectedCategory == 'All',
            ),
            for (final cat in categoryNames)
              _buildFilterPopupItem(
                value: cat,
                label: cat,
                icon: Icons.local_offer_outlined,
                isActive: _selectedCategory == cat,
              ),
          ],
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _selectedCategory != 'All'
                    ? AppConstants.posGreen
                    : AppConstants.posBorderMedium,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, 0.03),
                  blurRadius: 4,
                  offset: Offset(0, 1),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.category_outlined,
                  size: 18,
                  color: _selectedCategory != 'All'
                      ? AppConstants.posGreen
                      : AppConstants.posTextMedium,
                ),
                const SizedBox(width: 8),
                Text(
                  _selectedCategory == 'All' ? 'All Categories' : _selectedCategory,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _selectedCategory != 'All'
                        ? AppConstants.posGreenDark
                        : AppConstants.posTextDark,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: _selectedCategory != 'All'
                      ? AppConstants.posGreen
                      : AppConstants.posTextMedium,
                ),
              ],
            ),
          ),
        );

        // 6. Stock Type Dropdown Popup Filter
        final statusPopup = PopupMenuButton<String>(
          tooltip: 'Filter by stock status',
          offset: const Offset(0, 46),
          color: Colors.white,
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.16),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 190, maxWidth: 240, maxHeight: 300),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: AppConstants.posBorderMedium),
          ),
          onSelected: (val) {
            setState(() {
              _selectedStatus = val;
              _currentPage = 1;
              _showKeyboard = false;
            });
          },
          itemBuilder: (context) => [
            _buildFilterPopupItem(
              value: 'All',
              label: 'All Stock Status',
              icon: Icons.filter_list_rounded,
              isActive: _selectedStatus == 'All',
            ),
            _buildFilterPopupItem(
              value: 'In Stock',
              label: 'In Stock',
              icon: Icons.check_circle_outline_rounded,
              isActive: _selectedStatus == 'In Stock',
              iconColor: const Color(0xFF149B70),
            ),
            _buildFilterPopupItem(
              value: 'Low Stock',
              label: 'Low Stock',
              icon: Icons.warning_amber_rounded,
              isActive: _selectedStatus == 'Low Stock',
              iconColor: const Color(0xFFFF8700),
            ),
            _buildFilterPopupItem(
              value: 'Out of Stock',
              label: 'Out of Stock',
              icon: Icons.error_outline_rounded,
              isActive: _selectedStatus == 'Out of Stock',
              iconColor: const Color(0xFFE83C4A),
            ),
            _buildFilterPopupItem(
              value: 'Untrackable',
              label: 'Untrackable',
              icon: Icons.all_inclusive_rounded,
              isActive: _selectedStatus == 'Untrackable',
              iconColor: AppConstants.posTextMedium,
            ),
          ],
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _selectedStatus != 'All'
                    ? AppConstants.posGreen
                    : AppConstants.posBorderMedium,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, 0.03),
                  blurRadius: 4,
                  offset: Offset(0, 1),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.filter_alt_outlined,
                  size: 18,
                  color: _selectedStatus != 'All'
                      ? AppConstants.posGreen
                      : AppConstants.posTextMedium,
                ),
                const SizedBox(width: 8),
                Text(
                  _selectedStatus == 'All' ? 'All Stock Status' : _selectedStatus,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _selectedStatus != 'All'
                        ? AppConstants.posGreenDark
                        : AppConstants.posTextDark,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: _selectedStatus != 'All'
                      ? AppConstants.posGreen
                      : AppConstants.posTextMedium,
                ),
              ],
            ),
          ),
        );

        final refreshBtn = SizedBox(
          height: 40,
          child: ElevatedButton.icon(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded, size: 16, color: Colors.white),
            label: const Text(
              'Refresh',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        );

        final viewToggle = _buildDisplayModeToggle();

        // 7. Stock Sorting Dropdown Popup (High to Low / Low to High)
        final sortPopup = PopupMenuButton<StockSortOption>(
          tooltip: 'Sort by stock quantity',
          offset: const Offset(0, 46),
          color: Colors.white,
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.16),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 160, maxWidth: 220),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: AppConstants.posBorderMedium),
          ),
          onSelected: (val) {
            _setSortOption(val);
          },
          itemBuilder: (context) => [
            _buildSortPopupItem(
              value: StockSortOption.highToLow,
              label: 'High to Low',
              icon: Icons.trending_down_rounded,
              isActive: _sortOption == StockSortOption.highToLow,
            ),
            _buildSortPopupItem(
              value: StockSortOption.lowToHigh,
              label: 'Low to High',
              icon: Icons.trending_up_rounded,
              isActive: _sortOption == StockSortOption.lowToHigh,
            ),
          ],
          child: Container(
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppConstants.posBorderMedium,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color.fromRGBO(0, 0, 0, 0.03),
                  blurRadius: 4,
                  offset: Offset(0, 1),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _sortOption == StockSortOption.highToLow
                      ? Icons.arrow_downward_rounded
                      : Icons.arrow_upward_rounded,
                  size: 16,
                  color: AppConstants.posGreen,
                ),
                const SizedBox(width: 6),
                Text(
                  _sortOption == StockSortOption.highToLow ? 'High to Low' : 'Low to High',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posTextDark,
                  ),
                ),
                const SizedBox(width: 4),
                const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 18,
                  color: AppConstants.posTextMedium,
                ),
              ],
            ),
          ),
        );

        if (isNarrow) {
          return Column(
            children: [
              searchBox,
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    categoryPopup,
                    const SizedBox(width: 8),
                    statusPopup,
                    const SizedBox(width: 8),
                    viewToggle,
                    const SizedBox(width: 8),
                    sortPopup,
                    const SizedBox(width: 8),
                    refreshBtn,
                  ],
                ),
              ),
            ],
          );
        }

        return Row(
          children: [
            Expanded(child: searchBox),
            const SizedBox(width: 10),
            categoryPopup,
            const SizedBox(width: 10),
            statusPopup,
            const SizedBox(width: 10),
            viewToggle,
            const SizedBox(width: 10),
            sortPopup,
            const SizedBox(width: 10),
            refreshBtn,
          ],
        );
      },
    );
  }

  Widget _buildDisplayModeToggle() {
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppConstants.posBorderMedium),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.03),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ],
      ),
      padding: const EdgeInsets.all(3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildDisplayModeBtn(
            mode: ProductDisplayMode.grid,
            icon: Icons.grid_view_rounded,
            tooltip: 'Grid view',
          ),
          const SizedBox(width: 2),
          _buildDisplayModeBtn(
            mode: ProductDisplayMode.list,
            icon: Icons.view_list_rounded,
            tooltip: 'List view',
          ),
        ],
      ),
    );
  }

  Widget _buildDisplayModeBtn({
    required ProductDisplayMode mode,
    required IconData icon,
    required String tooltip,
  }) {
    final isActive = _displayMode == mode;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: () => _setDisplayMode(mode),
        borderRadius: BorderRadius.circular(7),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: isActive ? AppConstants.posGreen : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 18,
            color: isActive ? Colors.white : AppConstants.posTextMedium,
          ),
        ),
      ),
    );
  }

  PopupMenuItem<String> _buildFilterPopupItem({
    required String value,
    required String label,
    required IconData icon,
    required bool isActive,
    Color? iconColor,
  }) {
    return PopupMenuItem<String>(
      value: value,
      padding: EdgeInsets.zero,
      height: 42,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: isActive ? AppConstants.posGreenLight : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isActive ? AppConstants.posGreenBorder : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 17,
              color: isActive
                  ? AppConstants.posGreenDark
                  : (iconColor ?? AppConstants.posTextMedium),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  color: isActive ? AppConstants.posGreenDark : AppConstants.posTextDark,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (isActive) ...[
              const SizedBox(width: 6),
              const Icon(Icons.check_rounded, size: 16, color: AppConstants.posGreen),
            ],
          ],
        ),
      ),
    );
  }

  PopupMenuItem<StockSortOption> _buildSortPopupItem({
    required StockSortOption value,
    required String label,
    required IconData icon,
    required bool isActive,
  }) {
    return PopupMenuItem<StockSortOption>(
      value: value,
      padding: EdgeInsets.zero,
      height: 42,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: isActive ? AppConstants.posGreenLight : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isActive ? AppConstants.posGreenBorder : Colors.transparent,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 17,
              color: isActive ? AppConstants.posGreenDark : AppConstants.posTextMedium,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                  color: isActive ? AppConstants.posGreenDark : AppConstants.posTextDark,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (isActive) ...[
              const SizedBox(width: 6),
              const Icon(Icons.check_rounded, size: 16, color: AppConstants.posGreen),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildProductGrid(List<StockCatalogItem> items) {
    return LayoutBuilder(
      builder: (context, constraints) {
        int crossAxisCount = 7;
        if (constraints.maxWidth < 650) {
          crossAxisCount = 2;
        } else if (constraints.maxWidth < 950) {
          crossAxisCount = 4;
        }

        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: items.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            childAspectRatio: 0.82,
          ),
          itemBuilder: (context, index) {
            return _buildProductCard(items[index]);
          },
        );
      },
    );
  }

  Widget _buildProductList(List<StockCatalogItem> items) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final content = Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppConstants.posBorderMedium),
            boxShadow: const [
              BoxShadow(
                color: Color.fromRGBO(0, 0, 0, 0.03),
                blurRadius: 4,
                offset: Offset(0, 1),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              _buildProductListHeader(),
              ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: items.length,
                separatorBuilder: (context, index) => const Divider(
                  height: 1,
                  thickness: 1,
                  color: AppConstants.posBorderMedium,
                ),
                itemBuilder: (context, index) {
                  return _buildProductListRow(items[index]);
                },
              ),
            ],
          ),
        );

        if (constraints.maxWidth < 700) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 700),
              child: content,
            ),
          );
        }
        return content;
      },
    );
  }

  Widget _buildProductListHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: const BoxDecoration(
        color: Color(0xFFF9FAFB),
        border: Border(
          bottom: BorderSide(color: AppConstants.posBorderMedium),
        ),
      ),
      child: const Row(
        children: [
          Expanded(
            flex: 4,
            child: Text(
              'PRODUCT',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextMedium,
                letterSpacing: 0.5,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              'CATEGORY',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextMedium,
                letterSpacing: 0.5,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              'PRICE',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextMedium,
                letterSpacing: 0.5,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              'CURRENT STOCK',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextMedium,
                letterSpacing: 0.5,
              ),
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              'STATUS',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextMedium,
                letterSpacing: 0.5,
              ),
            ),
          ),
          SizedBox(
            width: 110,
            child: Text(
              'ACTION',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextMedium,
                letterSpacing: 0.5,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProductListRow(StockCatalogItem item) {
    final product = item.product;
    final status = getItemStatus(item);
    final badge = _getStockBadgeStyle(status);

    final Color stockColor;
    final String stockText;
    if (!item.trackStock) {
      stockColor = item.isManuallyOutOfStock
          ? const Color(0xFFDC3545)
          : AppConstants.posTextMedium;
      stockText = item.isManuallyOutOfStock
          ? 'Unlimited • Out of Stock'
          : 'Unlimited (∞)';
    } else {
      final s = item.stock ?? 0;
      stockColor = (item.isManuallyOutOfStock || !item.hasStockRecord || s <= 0)
          ? const Color(0xFFDC3545)
          : (s <= _lowStockLimit)
              ? const Color(0xFFE65C16)
              : const Color(0xFF08734E);
      stockText = item.isManuallyOutOfStock && s > 0
          ? '$s units • Unavailable'
          : '$s units';
    }

    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: () => _openStockItemModal(item),
        hoverColor: const Color(0xFFF9FAFB),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              // Product Name & Image
              Expanded(
                flex: 4,
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppConstants.posBackground,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppConstants.posBorderMedium),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ProductImage(
                        product: product,
                        fit: BoxFit.contain,
                        fallback: const Center(
                          child: Icon(
                            Icons.inventory_2_outlined,
                            size: 20,
                            color: AppConstants.posTextLight,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            product.name,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posTextDark,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            item.isVariation
                                ? '${item.variationLabel}${(item.sku != null && item.sku!.trim().isNotEmpty) ? ' • SKU: ${item.sku}' : ''}'
                                : ((item.sku != null && item.sku!.trim().isNotEmpty)
                                    ? 'SKU: ${item.sku}'
                                    : '#${product.id}'),
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppConstants.posTextLight,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // Category
              Expanded(
                flex: 2,
                child: Text(
                  product.categoryName ?? '—',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: AppConstants.posTextDark,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),

              // Price
              Expanded(
                flex: 2,
                child: Text(
                  formatCurrency(item.price),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ),
                ),
              ),

              // Current Stock
              Expanded(
                flex: 2,
                child: Row(
                  children: [
                    Icon(
                      item.trackStock
                          ? Icons.inventory_2_outlined
                          : Icons.all_inclusive_rounded,
                      size: 14,
                      color: stockColor,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      stockText,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: stockColor,
                      ),
                    ),
                  ],
                ),
              ),

              // Status Badge
              Expanded(
                flex: 2,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: badge.bg,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: badge.border),
                    ),
                    child: Text(
                      '${badge.prefix}$status',
                      style: TextStyle(
                        color: badge.text,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              ),

              // Action Button
              SizedBox(
                width: 110,
                height: 32,
                child: OutlinedButton(
                  onPressed: () => _openStockItemModal(item),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    side: const BorderSide(color: AppConstants.posGreen, width: 1.2),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                    backgroundColor: Colors.white,
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.edit_note_rounded, size: 15, color: AppConstants.posGreen),
                      SizedBox(width: 4),
                      Text(
                        'Update',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posGreen,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildProductCard(StockCatalogItem item) {
    final product = item.product;
    final status = getItemStatus(item);
    final badge = _getStockBadgeStyle(status);

    final Color stockColor;
    final String stockText;
    if (!item.trackStock) {
      stockColor = item.isManuallyOutOfStock
          ? const Color(0xFFDC3545)
          : AppConstants.posTextMedium;
      stockText = item.isManuallyOutOfStock
          ? 'Availability: Out of Stock'
          : 'Stock: Unlimited (∞)';
    } else {
      final s = item.stock ?? 0;
      stockColor = (item.isManuallyOutOfStock || !item.hasStockRecord || s <= 0)
          ? const Color(0xFFDC3545)
          : (s <= _lowStockLimit)
              ? const Color(0xFFE65C16)
              : const Color(0xFF08734E);
      stockText = item.isManuallyOutOfStock && s > 0
          ? 'Stock: $s (Unavailable)'
          : 'Stock: $s';
    }

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: () => _openStockItemModal(item),
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: AppConstants.posBorderMedium),
            boxShadow: const [
              BoxShadow(
                color: Color.fromRGBO(0, 0, 0, 0.04),
                blurRadius: 4,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top Section: Image & Badge
              Expanded(
                child: Stack(
                  children: [
                    Center(
                      child: ProductImage(
                        product: product,
                        fit: BoxFit.contain,
                        fallback: const Center(
                          child: Icon(
                            Icons.inventory_2_outlined,
                            size: 34,
                            color: AppConstants.posTextLight,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: badge.bg,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: badge.border),
                        ),
                        child: Text(
                          '${badge.prefix}$status',
                          style: TextStyle(
                            color: badge.text,
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 6),

              // Product Name (+ variation label if applicable)
              Text(
                item.displayName,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),

              const SizedBox(height: 3),

              // Product Price
              Text(
                formatCurrency(item.price),
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ),
              ),

              const SizedBox(height: 3),

              // Stock Count
              Row(
                children: [
                  Icon(
                    item.trackStock
                        ? Icons.inventory_2_outlined
                        : Icons.all_inclusive_rounded,
                    size: 13,
                    color: stockColor,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      stockText,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        color: stockColor,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 20),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.inventory_2_outlined,
            size: 56,
            color: AppConstants.posTextLight,
          ),
          const SizedBox(height: 12),
          const Text(
            'No products found matching filters',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: AppConstants.posTextDark,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Try clearing your search query or changing category and stock filters.',
            style: TextStyle(fontSize: 12, color: AppConstants.posTextMedium),
          ),
          const SizedBox(height: 14),
          OutlinedButton(
            onPressed: () {
              setState(() {
                _searchController.clear();
                _selectedCategory = 'All';
                _selectedStatus = 'All';
                _currentPage = 1;
              });
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: AppConstants.posGreen,
              side: const BorderSide(color: AppConstants.posGreen),
            ),
            child: const Text('Clear Filters'),
          ),
        ],
      ),
    );
  }

  Widget _buildPagination({
    required int totalFiltered,
    required int startIndex,
    required int totalPages,
  }) {
    final infoText = totalFiltered == 0
        ? 'No products found'
        : 'Showing ${startIndex + 1} – ${min(startIndex + _pageSize, totalFiltered)} of $totalFiltered products';

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          infoText,
          style: const TextStyle(
            fontSize: 12,
            color: AppConstants.posTextMedium,
            fontWeight: FontWeight.w500,
          ),
        ),
        Row(
          children: [
            // Previous Button
            if (totalPages > 1)
              _buildPageBtn(
                icon: Icons.chevron_left_rounded,
                label: '‹',
                tooltip: 'Previous page',
                isActive: false,
                onTap: _currentPage > 1
                    ? () => setState(() => _currentPage--)
                    : null,
              ),

            // Numbered Buttons
            for (int i = 1; i <= totalPages; i++)
              if (i == 1 ||
                  i == totalPages ||
                  (i >= _currentPage - 2 && i <= _currentPage + 2))
                _buildPageBtn(
                  label: '$i',
                  isActive: _currentPage == i,
                  onTap: () => setState(() => _currentPage = i),
                ),

            // Next Button
            if (totalPages > 1)
              _buildPageBtn(
                icon: Icons.chevron_right_rounded,
                label: '›',
                tooltip: 'Next page',
                isActive: false,
                onTap: _currentPage < totalPages
                    ? () => setState(() => _currentPage++)
                    : null,
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildPageBtn({
    String? label,
    IconData? icon,
    String? tooltip,
    required bool isActive,
    required VoidCallback? onTap,
  }) {
    final isDisabled = onTap == null;
    final btn = Container(
      margin: const EdgeInsets.only(left: 6),
      constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
      height: 38,
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          backgroundColor: isActive
              ? AppConstants.posGreen
              : isDisabled
                  ? const Color(0xFFF3F4F6)
                  : Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
            side: BorderSide(
              color: isActive
                  ? AppConstants.posGreen
                  : isDisabled
                      ? AppConstants.posBorderMedium.withValues(alpha: 0.5)
                      : AppConstants.posBorderMedium,
              width: 1.0,
            ),
          ),
          elevation: isActive ? 1 : 0,
        ),
        child: icon != null
            ? Icon(
                icon,
                size: 20,
                color: isDisabled
                    ? AppConstants.posTextLight
                    : isActive
                        ? Colors.white
                        : AppConstants.posTextDark,
              )
            : Text(
                label ?? '',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: isDisabled
                      ? AppConstants.posTextLight
                      : isActive
                          ? Colors.white
                          : AppConstants.posTextDark,
                ),
              ),
      ),
    );

    if (tooltip != null) {
      return Tooltip(message: tooltip, child: btn);
    }
    return btn;
  }
}

class _StockBadgeStyle {
  final Color bg;
  final Color text;
  final Color border;
  final String prefix;

  const _StockBadgeStyle({
    required this.bg,
    required this.text,
    required this.border,
    required this.prefix,
  });
}

_StockBadgeStyle _getStockBadgeStyle(String status) {
  if (status == 'Untrackable') {
    return const _StockBadgeStyle(
      bg: Color(0xFFF3F4F6),
      text: Color(0xFF4B5563),
      border: Color(0xFFE5E7EB),
      prefix: '∞ ',
    );
  } else if (status == 'Out of Stock') {
    return const _StockBadgeStyle(
      bg: Color(0xFFFFE0E4),
      text: Color(0xFFD60018),
      border: Color(0xFFFF9CA7),
      prefix: '! ',
    );
  } else if (status == 'Low Stock') {
    return const _StockBadgeStyle(
      bg: Color(0xFFFFEDC9),
      text: Color(0xFFB53B00),
      border: Color(0xFFFFD16B),
      prefix: '⚠ ',
    );
  } else {
    return const _StockBadgeStyle(
      bg: Color(0xFFD9FBE8),
      text: Color(0xFF006A37),
      border: Color(0xFF55DFA0),
      prefix: '',
    );
  }
}
