import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/dashboard_model.dart';

// ══════════════════════════════════════════════════════
//  CATEGORY DONUT CHART
//  Custom painted interactive donut chart displaying
//  category-wise sales distribution with animated entry,
//  slice hover expansion, and real-time center readout.
// ══════════════════════════════════════════════════════

class CategoryDonutChart extends StatefulWidget {
  final CategorySalesData data;
  final VoidCallback? onCategoryTap;

  const CategoryDonutChart({
    super.key,
    required this.data,
    this.onCategoryTap,
  });

  @override
  State<CategoryDonutChart> createState() => _CategoryDonutChartState();
}

class _CategoryDonutChartState extends State<CategoryDonutChart>
    with SingleTickerProviderStateMixin {
  int? _hoveredIndex;
  late AnimationController _animController;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _animation = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOutCubic,
    );
    _animController.forward();
  }

  @override
  void didUpdateWidget(covariant CategoryDonutChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) {
      _animController.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  String _money(double value) {
    final fixed = value.toStringAsFixed(2);
    final parts = fixed.split('.');
    final withSeparators = parts[0].replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'),
      (m) => '${m[1]},',
    );
    return '₹$withSeparators.${parts[1]}';
  }

  String _compactMoney(double value) {
    if (value >= 100000) {
      return '₹${(value / 100000).toStringAsFixed(1)}L';
    } else if (value >= 1000) {
      return '₹${(value / 1000).toStringAsFixed(1)}k';
    }
    return '₹${value.toStringAsFixed(0)}';
  }

  int? _getSliceIndexAtOffset(Offset localPos, Size size, List<CategorySalesShare> categories, double totalSales) {
    final center = Offset(size.width / 2, size.height / 2);
    final dx = localPos.dx - center.dx;
    final dy = localPos.dy - center.dy;
    final dist = math.sqrt(dx * dx + dy * dy);

    final outerRadius = math.min(size.width, size.height) / 2;
    const strokeWidth = 24.0;
    final innerRadius = outerRadius - strokeWidth;

    // Check if within the donut ring bounds (with 6px hit padding)
    if (dist < (innerRadius - 6) || dist > (outerRadius + 8)) {
      return null;
    }

    // Angle starting from 12 o'clock (-pi/2) going clockwise [0, 2*pi]
    double angle = math.atan2(dy, dx) + (math.pi / 2);
    if (angle < 0) {
      angle += 2 * math.pi;
    }

    if (totalSales <= 0) return null;

    double cumulative = 0;
    for (int i = 0; i < categories.length; i++) {
      final sweep = (categories[i].salesAmount / totalSales) * 2 * math.pi;
      if (angle >= cumulative && angle < (cumulative + sweep)) {
        return i;
      }
      cumulative += sweep;
    }

    return null;
  }

  @override
  Widget build(BuildContext context) {
    final topData = widget.data.toTopCategories(5);
    final categories = topData.categories;
    final totalSales = topData.totalSales;
    final hasData = categories.isNotEmpty && totalSales > 0;

    if (!hasData) {
      return _buildEmptyState();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 420;

        if (isNarrow) {
          return Column(
            children: [
              _buildChartVisual(categories, totalSales, 180),
              const SizedBox(height: 16),
              _buildLegendList(categories),
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: 180,
              height: 180,
              child: _buildChartVisual(categories, totalSales, 180),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: _buildLegendList(categories),
            ),
          ],
        );
      },
    );
  }

  Widget _buildChartVisual(
    List<CategorySalesShare> categories,
    double totalSales,
    double dimension,
  ) {
    final activeItem = (_hoveredIndex != null && _hoveredIndex! < categories.length)
        ? categories[_hoveredIndex!]
        : null;

    return MouseRegion(
      onHover: (event) {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null) return;
        final idx = _getSliceIndexAtOffset(event.localPosition, Size(dimension, dimension), categories, totalSales);
        if (idx != _hoveredIndex) {
          setState(() => _hoveredIndex = idx);
        }
      },
      onExit: (_) => setState(() => _hoveredIndex = null),
      child: GestureDetector(
        onTapDown: (details) {
          final idx = _getSliceIndexAtOffset(details.localPosition, Size(dimension, dimension), categories, totalSales);
          setState(() => _hoveredIndex = idx);
        },
        child: SizedBox(
          width: dimension,
          height: dimension,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedBuilder(
                animation: _animation,
                builder: (context, child) {
                  return CustomPaint(
                    size: Size(dimension, dimension),
                    painter: _DonutChartPainter(
                      categories: categories,
                      totalSales: totalSales,
                      progress: _animation.value,
                      hoveredIndex: _hoveredIndex,
                    ),
                  );
                },
              ),
              // Center readout
              Container(
                width: dimension - 64,
                height: dimension - 64,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(6.0),
                    child: activeItem != null
                        ? Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                activeItem.categoryName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppConstants.posTextLight,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${activeItem.percentage.toStringAsFixed(1)}%',
                                style: GoogleFonts.inter(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: activeItem.color,
                                  letterSpacing: -0.5,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              Text(
                                _compactMoney(activeItem.salesAmount),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          )
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'TOTAL SALES',
                                style: GoogleFonts.inter(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: const Color(0xFF94A3B8),
                                  letterSpacing: 0.5,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _compactMoney(totalSales),
                                style: GoogleFonts.inter(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: AppConstants.posTextDark,
                                  letterSpacing: -0.5,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              Text(
                                '${categories.length} Categories',
                                style: GoogleFonts.inter(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: AppConstants.posTextLight,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLegendList(List<CategorySalesShare> categories) {
    // Scrollable or compact column of top 5 categories
    final displayList = categories.take(5).toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: displayList.asMap().entries.map((entry) {
        final idx = entry.key;
        final item = entry.value;
        final isHovered = _hoveredIndex == idx;

        return MouseRegion(
          onEnter: (_) => setState(() => _hoveredIndex = idx),
          onExit: (_) => setState(() => _hoveredIndex = null),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            margin: const EdgeInsets.only(bottom: 3),
            decoration: BoxDecoration(
              color: isHovered
                  ? item.color.withValues(alpha: 0.08)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                // Color Pill / Dot
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: item.color,
                    shape: BoxShape.circle,
                    boxShadow: isHovered
                        ? [
                            BoxShadow(
                              color: item.color.withValues(alpha: 0.4),
                              blurRadius: 6,
                              offset: const Offset(0, 1),
                            )
                          ]
                        : null,
                  ),
                ),
                const SizedBox(width: 8),
                // Category Name & Volume
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.categoryName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: isHovered ? FontWeight.w800 : FontWeight.w600,
                          color: isHovered ? AppConstants.posTextDark : const Color(0xFF334155),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        '${item.unitsSold} units',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.w500,
                          color: AppConstants.posTextLight,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                // Revenue Amount & Share Badge
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _money(item.salesAmount),
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 1),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: item.color.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '${item.percentage.toStringAsFixed(1)}%',
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: item.color,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildEmptyState() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(
              Icons.donut_small_rounded,
              color: AppConstants.posTextLight,
              size: 24,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            'No Category Sales Today',
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 3),
          Text(
            'Category revenue breakdown will appear here once orders are placed.',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 11,
              color: AppConstants.posTextLight,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════
//  DONUT CHART PAINTER
// ══════════════════════════════════════════════════════

class _DonutChartPainter extends CustomPainter {
  final List<CategorySalesShare> categories;
  final double totalSales;
  final double progress;
  final int? hoveredIndex;

  _DonutChartPainter({
    required this.categories,
    required this.totalSales,
    required this.progress,
    this.hoveredIndex,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (categories.isEmpty || totalSales <= 0) return;

    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = math.min(size.width, size.height) / 2 - 6;
    const baseStroke = 22.0;

    // Track background
    final bgPaint = Paint()
      ..color = const Color(0xFFF1F5F9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = baseStroke;
    canvas.drawCircle(center, baseRadius - (baseStroke / 2), bgPaint);

    double startAngle = -math.pi / 2; // 12 o'clock
    final maxTotalSweep = 2 * math.pi * progress;
    double currentDrawnSweep = 0;

    const gapAngle = 0.04; // small angular separation between segments

    for (int i = 0; i < categories.length; i++) {
      final item = categories[i];
      final fullSweep = (item.salesAmount / totalSales) * 2 * math.pi;

      if (currentDrawnSweep >= maxTotalSweep) break;

      final remainingSweepAllowed = maxTotalSweep - currentDrawnSweep;
      final actualSweep = math.min(fullSweep, remainingSweepAllowed);

      final isHovered = hoveredIndex == i;
      final strokeWidth = isHovered ? baseStroke + 4 : baseStroke;
      final radius = isHovered
          ? baseRadius - (baseStroke / 2) + 2
          : baseRadius - (baseStroke / 2);

      final sliceSweep = (actualSweep - gapAngle) > 0 ? (actualSweep - gapAngle) : actualSweep;

      final paint = Paint()
        ..color = item.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;

      if (isHovered) {
        // Subtle glow for hovered slice
        final glowPaint = Paint()
          ..color = item.color.withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth + 4
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);

        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          startAngle + (gapAngle / 2),
          sliceSweep,
          false,
          glowPaint,
        );
      }

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle + (gapAngle / 2),
        sliceSweep,
        false,
        paint,
      );

      startAngle += actualSweep;
      currentDrawnSweep += actualSweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutChartPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.hoveredIndex != hoveredIndex ||
        oldDelegate.totalSales != totalSales ||
        oldDelegate.categories != categories;
  }
}
