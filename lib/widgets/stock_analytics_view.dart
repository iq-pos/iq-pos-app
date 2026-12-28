import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../constants/app_constants.dart';
import '../models/category_model.dart';
import '../models/product_model.dart';
import '../models/stock_record_model.dart';
import '../state/stock_store.dart';
import 'product_image.dart';

/// Stock Analytics and Summary View displaying KPI cards, donut distribution charts,
/// Products with High Stock, Product Status Overview (Active/Inactive with View popups),
/// Low Stock Alerts, and unit count summaries.
/// All metrics are calculated locally from SQLite product data without hardcoded values.
class StockAnalyticsView extends StatefulWidget {
  final List<ProductModel> products;
  final List<CategoryModel> categories;
  final List<StockCatalogItem>? stockItems;
  final ValueChanged<ProductModel>? onProductTap;
  final ValueChanged<StockCatalogItem>? onStockItemTap;
  final VoidCallback? onViewAllStock;

  const StockAnalyticsView({
    super.key,
    required this.products,
    required this.categories,
    this.stockItems,
    this.onProductTap,
    this.onStockItemTap,
    this.onViewAllStock,
  });

  @override
  State<StockAnalyticsView> createState() => _StockAnalyticsViewState();
}

class _StockAnalyticsViewState extends State<StockAnalyticsView> {
  static const int _lowStockLimit = 10;

  @override
  Widget build(BuildContext context) {
    final products = widget.products;
    final items = widget.stockItems ?? StockStore.instance.buildCatalogItems(products);

    String itemStatus(StockCatalogItem item) {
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

    // 1. Separate trackable (finite stock) vs untrackable (infinite stock)
    final trackedItems = items.where((i) => i.trackStock).toList();

    final trackedCount = trackedItems.length;
    final untrackedCount = items.where((i) => itemStatus(i) == 'Untrackable').length;

    // Include Availability=OutOfStock items (tracked or untracked) in Out of Stock counts
    final inStockCount = items.where((i) => itemStatus(i) == 'In Stock').length;
    final lowStockCount = items.where((i) => itemStatus(i) == 'Low Stock').length;
    final outStockCount = items.where((i) => itemStatus(i) == 'Out of Stock').length;
    final statusTotal = inStockCount + lowStockCount + outStockCount;

    final inStockPct = statusTotal > 0 ? ((inStockCount / statusTotal) * 100).round() : 0;
    final lowStockPct = statusTotal > 0 ? ((lowStockCount / statusTotal) * 100).round() : 0;
    final outStockPct = statusTotal > 0 ? ((outStockCount / statusTotal) * 100).round() : 0;

    // Dynamic stock units summation (calculated dynamically ONLY for tracked entries)
    int totalUnits = 0;
    int availableUnits = 0;
    int lowStockUnits = 0;
    for (final item in trackedItems) {
      final s = item.stock ?? 0;
      totalUnits += s;
      if (s > _lowStockLimit) {
        availableUnits += s;
      } else if (s > 0) {
        lowStockUnits += s;
      }
    }

    // Items with High Stock (highest available stock among tracked entries, descending)
    final highStockList = trackedItems.where((i) => (i.stock ?? 0) > 0).toList()
      ..sort((a, b) => (b.stock ?? 0).compareTo(a.stock ?? 0));
    final maxStock = highStockList.isNotEmpty ? math.max(1, highStockList.first.stock ?? 1) : 1;

    // Low Stock & Out of Stock Alerts (includes Availability=OutOfStock items)
    final lowStockAlerts = items
        .where((i) {
          final st = itemStatus(i);
          return st == 'Out of Stock' || st == 'Low Stock';
        })
        .toList()
      ..sort((a, b) {
        final aOut = itemStatus(a) == 'Out of Stock' ? 0 : 1;
        final bOut = itemStatus(b) == 'Out of Stock' ? 0 : 1;
        if (aOut != bOut) return aOut.compareTo(bOut);
        return (a.stock ?? 0).compareTo(b.stock ?? 0);
      });

    // Active & Inactive Products
    final activeProducts = products.where((p) => p.status.toLowerCase() == 'active').toList();
    final inactiveProducts = products.where((p) => p.status.toLowerCase() == 'inactive').toList();

    // Category Distribution
    final categoryCounts = <String, int>{};
    for (final item in items) {
      final catName = item.product.categoryName;
      final cat = (catName != null && catName.trim().isNotEmpty)
          ? catName.trim()
          : 'Others';
      categoryCounts[cat] = (categoryCounts[cat] ?? 0) + 1;
    }
    final sortedCategories = categoryCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. KPI Summary Cards (Tracked Products, In Stock, Low Stock, Out of Stock, Untrackable)
        _buildSummaryCards(
          totalTracked: trackedCount,
          inStock: inStockCount,
          inStockPct: inStockPct,
          lowStock: lowStockCount,
          lowStockPct: lowStockPct,
          outStock: outStockCount,
          outStockPct: outStockPct,
          untrackable: untrackedCount,
        ),
        const SizedBox(height: 16),

        // 2. Upper Analytics Grid (Stock Overview, Products with High Stock, By Category)
        // Consistent 310px height across all 3 cards with side-by-side layout on tablets & desktop
        LayoutBuilder(
          builder: (context, constraints) {
            final isNarrow = constraints.maxWidth < 750;
            if (isNarrow) {
              return Column(
                children: [
                  _buildStockOverviewPanel(
                    totalTracked: trackedCount,
                    inStock: inStockCount,
                    inStockPct: inStockPct,
                    lowStock: lowStockCount,
                    lowStockPct: lowStockPct,
                    outStock: outStockCount,
                    outStockPct: outStockPct,
                  ),
                  const SizedBox(height: 14),
                  _buildHighStockPanel(highStockList, maxStock),
                  const SizedBox(height: 14),
                  _buildCategoryAnalysisPanel(
                    total: items.length,
                    categoryEntries: sortedCategories,
                  ),
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 10,
                  child: _buildStockOverviewPanel(
                    totalTracked: trackedCount,
                    inStock: inStockCount,
                    inStockPct: inStockPct,
                    lowStock: lowStockCount,
                    lowStockPct: lowStockPct,
                    outStock: outStockCount,
                    outStockPct: outStockPct,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  flex: 13,
                  child: _buildHighStockPanel(highStockList, maxStock),
                ),
                const SizedBox(width: 14),
                Expanded(
                  flex: 10,
                  child: _buildCategoryAnalysisPanel(
                    total: items.length,
                    categoryEntries: sortedCategories,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),

        // 3. Lower Analytics Grid (Product Status Overview, Low Stock Alerts, Stock Summary)
        // Consistent 295px height across all 3 cards with side-by-side layout
        LayoutBuilder(
          builder: (context, constraints) {
            final isNarrow = constraints.maxWidth < 750;
            if (isNarrow) {
              return Column(
                children: [
                  _buildProductStatusOverviewPanel(
                    activeProducts: activeProducts,
                    inactiveProducts: inactiveProducts,
                  ),
                  const SizedBox(height: 14),
                  _buildLowStockAlertsPanel(lowStockAlerts),
                  const SizedBox(height: 14),
                  _buildStockSummaryPanel(
                    totalItems: totalUnits,
                    available: availableUnits,
                    lowStock: lowStockUnits,
                    outStock: outStockCount,
                    untrackedCount: untrackedCount,
                  ),
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 10,
                  child: _buildProductStatusOverviewPanel(
                    activeProducts: activeProducts,
                    inactiveProducts: inactiveProducts,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  flex: 13,
                  child: _buildLowStockAlertsPanel(lowStockAlerts),
                ),
                const SizedBox(width: 14),
                Expanded(
                  flex: 10,
                  child: _buildStockSummaryPanel(
                    totalItems: totalUnits,
                    available: availableUnits,
                    lowStock: lowStockUnits,
                    outStock: outStockCount,
                    untrackedCount: untrackedCount,
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  // ── Summary Cards ──────────────────────────────────────────

  Widget _buildSummaryCards({
    required int totalTracked,
    required int inStock,
    required int inStockPct,
    required int lowStock,
    required int lowStockPct,
    required int outStock,
    required int outStockPct,
    required int untrackable,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 950;
        final cardWidth = isCompact
            ? (constraints.maxWidth - 12) / 2
            : (constraints.maxWidth - 48) / 5;

        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _buildSummaryCard(
              title: 'Total Products',
              countText: '$totalTracked',
              percentageText: '',
              icon: Icons.inventory_2_outlined,
              iconColor: AppConstants.posGreen,
              iconBg: AppConstants.posGreenLight,
              gradientColors: const [Color(0xFFFFFFFF), Color(0xFFF3FBF5)],
              borderColor: AppConstants.posGreenBorder,
              textColor: AppConstants.posGreenDark,
              width: cardWidth,
            ),
            _buildSummaryCard(
              title: 'In Stock',
              countText: '$inStock',
              percentageText: '($inStockPct%)',
              icon: Icons.check_circle_outline_rounded,
              iconColor: Colors.white,
              iconBg: const Color(0xFF24A979),
              gradientColors: const [Color(0xFFFFFFFF), Color(0xFFEAFCF3)],
              borderColor: const Color(0xFFD1F3E0),
              textColor: const Color(0xFF08734E),
              width: cardWidth,
            ),
            _buildSummaryCard(
              title: 'Low Stock',
              countText: '$lowStock',
              percentageText: '($lowStockPct%)',
              icon: Icons.warning_amber_rounded,
              iconColor: const Color(0xFFFF9000),
              iconBg: const Color(0xFFFFF0D9),
              gradientColors: const [Color(0xFFFFFFFF), Color(0xFFFFF4E8)],
              borderColor: const Color(0xFFFFE2C3),
              textColor: const Color(0xFFD75A00),
              width: cardWidth,
            ),
            _buildSummaryCard(
              title: 'Out of Stock',
              countText: '$outStock',
              percentageText: '($outStockPct%)',
              icon: Icons.error_outline_rounded,
              iconColor: Colors.white,
              iconBg: const Color(0xFFED3945),
              gradientColors: const [Color(0xFFFFFFFF), Color(0xFFFFF0F2)],
              borderColor: const Color(0xFFFFD5DC),
              textColor: const Color(0xFFDF252E),
              width: cardWidth,
            ),
            _buildSummaryCard(
              title: 'Untrackable',
              countText: '$untrackable',
              percentageText: '',
              icon: Icons.all_inclusive_rounded,
              iconColor: AppConstants.posTextMedium,
              iconBg: const Color(0xFFF0F1F5),
              gradientColors: const [Color(0xFFFFFFFF), Color(0xFFF8F9FB)],
              borderColor: AppConstants.posBorderMedium,
              textColor: AppConstants.posTextDark,
              width: cardWidth,
            ),
          ],
        );
      },
    );
  }

  Widget _buildSummaryCard({
    required String title,
    required String countText,
    required String percentageText,
    required IconData icon,
    required Color iconColor,
    required Color iconBg,
    required List<Color> gradientColors,
    required Color borderColor,
    required Color textColor,
    required double width,
  }) {
    return Container(
      width: width,
      height: 92,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradientColors,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.03),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: iconBg,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              color: iconColor,
              size: 24,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppConstants.posTextMedium,
                    fontWeight: FontWeight.w500,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      countText,
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        color: textColor,
                      ),
                    ),
                    if (percentageText.isNotEmpty) ...[
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          percentageText,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: textColor.withValues(alpha: 0.85),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Upper Panel 1: Stock Overview Donut ─────────────────────

  Widget _buildStockOverviewPanel({
    required int totalTracked,
    required int inStock,
    required int inStockPct,
    required int lowStock,
    required int lowStockPct,
    required int outStock,
    required int outStockPct,
  }) {
    final slices = [
      _DonutSlice(value: inStock.toDouble(), color: const Color(0xFF20A873)),
      _DonutSlice(value: lowStock.toDouble(), color: const Color(0xFFFF9200)),
      _DonutSlice(value: outStock.toDouble(), color: const Color(0xFFF13D46)),
    ];

    return Container(
      height: 310,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppConstants.posBorderMedium),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.03),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildPanelTitle(
            icon: Icons.pie_chart_outline_rounded,
            title: 'Stock Overview',
            iconColor: AppConstants.posGreen,
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Center(
              child: Row(
                children: [
                  SizedBox(
                    width: 110,
                    height: 110,
                    child: CustomPaint(
                      painter: _DonutChartPainter(slices: slices, strokeWidth: 16),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '$totalTracked',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: AppConstants.posTextDark,
                              ),
                            ),
                            const Text(
                              'Tracked',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildLegendRow(
                          dotColor: const Color(0xFF20A873),
                          title: 'In Stock',
                          subtitle: '$inStock ($inStockPct%)',
                        ),
                        const SizedBox(height: 8),
                        _buildLegendRow(
                          dotColor: const Color(0xFFFF9200),
                          title: 'Low Stock',
                          subtitle: '$lowStock ($lowStockPct%)',
                        ),
                        const SizedBox(height: 8),
                        _buildLegendRow(
                          dotColor: const Color(0xFFF13D46),
                          title: 'Out of Stock',
                          subtitle: '$outStock ($outStockPct%)',
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Upper Panel 2: Products with High Stock ──────────────────

  Widget _buildHighStockPanel(List<StockCatalogItem> highStockItems, int maxStock) {
    return Container(
      height: 310,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppConstants.posBorderMedium),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.03),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildPanelTitle(
            icon: Icons.trending_up_rounded,
            title: 'Products with High Stock',
            iconColor: AppConstants.posGreen,
            trailing: widget.onViewAllStock != null
                ? InkWell(
                    onTap: widget.onViewAllStock,
                    borderRadius: BorderRadius.circular(6),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'View All',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posGreen,
                            ),
                          ),
                          SizedBox(width: 2),
                          Icon(
                            Icons.arrow_forward_rounded,
                            size: 13,
                            color: AppConstants.posGreen,
                          ),
                        ],
                      ),
                    ),
                  )
                : null,
          ),
          const SizedBox(height: 14),
          if (highStockItems.isEmpty)
            const Expanded(
              child: Center(
                child: Text(
                  'No products with recorded stock',
                  style: TextStyle(fontSize: 12, color: AppConstants.posTextLight),
                ),
              ),
            )
          else
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final item in highStockItems.take(5))
                      InkWell(
                        onTap: () => widget.onStockItemTap != null
                            ? widget.onStockItemTap!(item)
                            : widget.onProductTap?.call(item.product),
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: AppConstants.posBackground,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: AppConstants.posBorder),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: ProductImage(
                                  product: item.product,
                                  fit: BoxFit.contain,
                                  fallback: const Center(
                                    child: Icon(Icons.fastfood_outlined, size: 16, color: AppConstants.posTextLight),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.displayName,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: AppConstants.posTextDark,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 3),
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(6),
                                      child: LinearProgressIndicator(
                                        value: ((item.stock ?? 0) / maxStock).clamp(0.0, 1.0),
                                        minHeight: 5,
                                        backgroundColor: AppConstants.posBorderMedium,
                                        valueColor: const AlwaysStoppedAnimation(AppConstants.posGreen),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                '${item.stock ?? 0}',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: AppConstants.posTextDark,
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
        ],
      ),
    );
  }

  // ── Upper Panel 3: Category Analysis Donut ─────────────────

  Widget _buildCategoryAnalysisPanel({
    required int total,
    required List<MapEntry<String, int>> categoryEntries,
  }) {
    const palette = [
      AppConstants.posGreen,
      Color(0xFF3B82F6),
      Color(0xFFFF9200),
      Color(0xFF8B5CF6),
      Color(0xFFE83C4A),
    ];

    final topEntries = categoryEntries.take(4).toList();
    final othersCount = categoryEntries.skip(4).fold(0, (sum, e) => sum + e.value);
    if (othersCount > 0) {
      topEntries.add(MapEntry('Others', othersCount));
    }

    final slices = <_DonutSlice>[];
    for (int i = 0; i < topEntries.length; i++) {
      slices.add(_DonutSlice(
        value: topEntries[i].value.toDouble(),
        color: palette[i % palette.length],
      ));
    }

    return Container(
      height: 310,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppConstants.posBorderMedium),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.03),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildPanelTitle(
            icon: Icons.category_outlined,
            title: 'By Category',
            iconColor: AppConstants.posGreen,
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Center(
              child: Row(
                children: [
                  SizedBox(
                    width: 110,
                    height: 110,
                    child: CustomPaint(
                      painter: _DonutChartPainter(slices: slices, strokeWidth: 16),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '$total',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: AppConstants.posTextDark,
                              ),
                            ),
                            const Text(
                              'Total',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (int i = 0; i < topEntries.length; i++) ...[
                          if (i > 0) const SizedBox(height: 6),
                          _buildLegendRow(
                            dotColor: palette[i % palette.length],
                            title: topEntries[i].key,
                            subtitle: total > 0
                                ? '${topEntries[i].value} (${((topEntries[i].value / total) * 100).round()}%)'
                                : '${topEntries[i].value}',
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Lower Panel 1: Product Status Overview (Active & Inactive) ─

  Widget _buildProductStatusOverviewPanel({
    required List<ProductModel> activeProducts,
    required List<ProductModel> inactiveProducts,
  }) {
    return Container(
      height: 295,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppConstants.posBorderMedium),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.03),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildPanelTitle(
            icon: Icons.fact_check_outlined,
            title: 'Product Status Overview',
            iconColor: AppConstants.posGreen,
          ),
          const SizedBox(height: 14),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _buildStatusCard(
                    title: 'Active Products',
                    count: activeProducts.length,
                    statusColor: const Color(0xFF20A873),
                    statusBg: const Color(0xFFEAFCF3),
                    icon: Icons.check_circle_outline_rounded,
                    onView: () => _showProductListDialog(
                      context: context,
                      title: 'Active Products',
                      products: activeProducts,
                      accentColor: const Color(0xFF20A873),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildStatusCard(
                    title: 'Inactive Products',
                    count: inactiveProducts.length,
                    statusColor: const Color(0xFFE83C4A),
                    statusBg: const Color(0xFFFFECEF),
                    icon: Icons.pause_circle_outline_rounded,
                    onView: () => _showProductListDialog(
                      context: context,
                      title: 'Inactive Products',
                      products: inactiveProducts,
                      accentColor: const Color(0xFFE83C4A),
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

  Widget _buildStatusCard({
    required String title,
    required int count,
    required Color statusColor,
    required Color statusBg,
    required IconData icon,
    required VoidCallback onView,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        color: AppConstants.posBackground,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppConstants.posBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: statusBg,
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: statusColor, size: 16),
              ),
              OutlinedButton(
                onPressed: onView,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppConstants.posGreenDark,
                  side: const BorderSide(color: AppConstants.posGreen),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.visibility_outlined, size: 12),
                    SizedBox(width: 2),
                    Text(
                      'View',
                      style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$count',
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextMedium,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Lower Panel 2: Low Stock Alerts ────────────────────────

  Widget _buildLowStockAlertsPanel(List<StockCatalogItem> lowStockItems) {
    return Container(
      height: 295,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppConstants.posBorderMedium),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.03),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildPanelTitle(
            icon: Icons.notification_important_outlined,
            title: 'Low Stock Alerts',
            titleColor: const Color(0xFFE52E2E),
            iconColor: const Color(0xFFED3333),
          ),
          const SizedBox(height: 10),
          if (lowStockItems.isEmpty)
            const Expanded(
              child: Center(
                child: Text(
                  'No low stock alerts. All items are healthy!',
                  style: TextStyle(
                    fontSize: 12,
                    color: Color(0xFF149B70),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            )
          else ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: AppConstants.posBackground,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: Text(
                      'Product',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ),
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text(
                      'Current Stock',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ),
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: Text(
                      'Status',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: EdgeInsets.zero,
                physics: const BouncingScrollPhysics(),
                children: [
                  for (final item in lowStockItems.take(5)) ...[
                    InkWell(
                      onTap: () => widget.onStockItemTap != null
                          ? widget.onStockItemTap!(item)
                          : widget.onProductTap?.call(item.product),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                        decoration: const BoxDecoration(
                          border: Border(bottom: BorderSide(color: Color(0xFFEFEDF7))),
                        ),
                        child: Row(
                          children: [
                            // Product Thumbnail + Name
                            Expanded(
                              flex: 5,
                              child: Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 28,
                                    decoration: BoxDecoration(
                                      color: AppConstants.posBackground,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: ProductImage(
                                      product: item.product,
                                      fit: BoxFit.contain,
                                      fallback: const Icon(Icons.fastfood_outlined, size: 14, color: AppConstants.posTextLight),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      item.displayName,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: AppConstants.posTextDark,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            // Stock Number
                            Expanded(
                              flex: 3,
                              child: Text(
                                item.trackStock ? '${item.stock ?? 0}' : '∞',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFFED2929),
                                ),
                              ),
                            ),
                            // Status Badge
                            Expanded(
                              flex: 3,
                              child: Builder(
                                builder: (_) {
                                  final isOut =
                                      item.isManuallyOutOfStock ||
                                      item.stockStatus == 'OutOfStock' ||
                                      (item.trackStock &&
                                          (!item.hasStockRecord ||
                                              (item.stock ?? 0) <= 0));
                                  return Align(
                                    alignment: Alignment.centerRight,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isOut
                                            ? const Color(0xFFFFE0E9)
                                            : const Color(0xFFFFF0C5),
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: Text(
                                        isOut ? 'Out of Stock' : 'Low Stock',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: isOut
                                              ? const Color(0xFFE00036)
                                              : const Color(0xFFDC6800),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  // ── Lower Panel 3: Stock Summary ───────────────────────────

  Widget _buildStockSummaryPanel({
    required int totalItems,
    required int available,
    required int lowStock,
    required int outStock,
    required int untrackedCount,
  }) {
    return Container(
      height: 295,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppConstants.posBorderMedium),
        boxShadow: const [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, 0.03),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildPanelTitle(
            icon: Icons.summarize_outlined,
            title: 'Stock Summary',
            iconColor: AppConstants.posGreen,
          ),
          const SizedBox(height: 8),
          _buildSummaryLine(icon: Icons.inventory_2_outlined, iconColor: AppConstants.posGreen, label: 'Total Stock Items', value: '$totalItems'),
          _buildSummaryLine(icon: Icons.check_circle_outline_rounded, iconColor: const Color(0xFF20A873), label: 'Available Stock', value: '$available'),
          _buildSummaryLine(icon: Icons.warning_amber_rounded, iconColor: const Color(0xFFFF9200), label: 'Low Stock Items', value: '$lowStock'),
          _buildSummaryLine(icon: Icons.cancel_outlined, iconColor: const Color(0xFFED3945), label: 'Out of Stock Items', value: '$outStock'),
          const SizedBox(height: 12),
          // Modified to display Non-Trackable Products count instead of the previous message
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppConstants.posGreenBorder),
            ),
            child: Row(
              children: [
                const Icon(Icons.all_inclusive_rounded, size: 18, color: AppConstants.posGreen),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'Non-Trackable Products',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppConstants.posGreenDark,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '$untrackedCount',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: AppConstants.posGreenDark,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryLine({
    required IconData icon,
    required Color iconColor,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFEEEDF6))),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 18,
            color: iconColor,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: AppConstants.posTextDark,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            value,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: AppConstants.posTextDark,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPanelTitle({
    required IconData icon,
    required String title,
    Color titleColor = AppConstants.posTextDark,
    Color iconColor = AppConstants.posGreen,
    Widget? trailing,
  }) {
    return Row(
      children: [
        Icon(
          icon,
          size: 20,
          color: iconColor,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: titleColor,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ?trailing,
      ],
    );
  }

  Widget _buildLegendRow({
    required Color dotColor,
    required String title,
    required String subtitle,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 12,
          height: 12,
          margin: const EdgeInsets.only(top: 3),
          decoration: BoxDecoration(
            color: dotColor,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: AppConstants.posTextDark,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppConstants.posTextMedium,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Scrollable Dialog for Active / Inactive Products ─────────

  void _showProductListDialog({
    required BuildContext context,
    required String title,
    required List<ProductModel> products,
    required Color accentColor,
  }) {
    showDialog(
      context: context,
      builder: (ctx) {
        return Dialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: 600,
              maxHeight: 650,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Dialog Header
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                  decoration: const BoxDecoration(
                    border: Border(bottom: BorderSide(color: AppConstants.posBorderMedium)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: accentColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '$title (${products.length})',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: AppConstants.posTextDark,
                            ),
                          ),
                        ],
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 20, color: AppConstants.posTextMedium),
                        onPressed: () => Navigator.of(ctx).pop(),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                ),

                // Scrollable Products List
                if (products.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(
                      child: Text(
                        'No products found in this status',
                        style: TextStyle(fontSize: 13, color: AppConstants.posTextMedium),
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      shrinkWrap: true,
                      itemCount: products.length,
                      separatorBuilder: (_, index) => const Divider(height: 1, color: AppConstants.posBorder),
                      itemBuilder: (context, idx) {
                        final p = products[idx];
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              Container(
                                width: 44,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: AppConstants.posBackground,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: AppConstants.posBorder),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: ProductImage(
                                  product: p,
                                  fit: BoxFit.contain,
                                  fallback: const Icon(
                                    Icons.fastfood_outlined,
                                    size: 18,
                                    color: AppConstants.posTextLight,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.name,
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: AppConstants.posTextDark,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    if (p.categoryName != null && p.categoryName!.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        p.categoryName!,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: AppConstants.posTextLight,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Text(
                                p.trackStock
                                    ? 'Stock: ${p.stock ?? 0}'
                                    : 'Unlimited',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: p.trackStock && (p.stock ?? 0) <= 10
                                      ? AppConstants.posOrange
                                      : AppConstants.posGreenDark,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),

                // Dialog Footer with Close button
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: AppConstants.posBorderMedium)),
                  ),
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    style: TextButton.styleFrom(
                      backgroundColor: AppConstants.posBackground,
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: const Text(
                      'Close',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posTextDark,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ── Chart Helper Data & Painters ─────────────────────────────

class _DonutSlice {
  final double value;
  final Color color;
  _DonutSlice({required this.value, required this.color});
}

class _DonutChartPainter extends CustomPainter {
  final List<_DonutSlice> slices;
  final double strokeWidth;

  _DonutChartPainter({required this.slices, required this.strokeWidth});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final total = slices.fold(0.0, (sum, s) => sum + s.value);

    if (total <= 0) {
      final paint = Paint()
        ..color = AppConstants.posBorderMedium
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth;
      canvas.drawCircle(center, radius, paint);
      return;
    }

    final rect = Rect.fromCircle(center: center, radius: radius);
    double startAngle = -math.pi / 2;

    for (final slice in slices) {
      if (slice.value <= 0) continue;
      final sweepAngle = (slice.value / total) * 2 * math.pi;
      final paint = Paint()
        ..color = slice.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      startAngle += sweepAngle;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutChartPainter oldDelegate) => true;
}
