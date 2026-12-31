import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';

class ProductUnitsBarChart extends StatefulWidget {
  final List<Map<String, dynamic>> products; // Top 5 products by units sold
  final double height;

  const ProductUnitsBarChart({
    super.key,
    required this.products,
    this.height = 380,
  });

  @override
  State<ProductUnitsBarChart> createState() => _ProductUnitsBarChartState();
}

class _ProductUnitsBarChartState extends State<ProductUnitsBarChart>
    with SingleTickerProviderStateMixin {
  late AnimationController _animController;
  int? _hoveredIndex;

  // Modern Green / Emerald palette variants for visual depth
  static const List<List<Color>> _emeraldGradients = [
    [Color(0xFF10B981), Color(0xFF047857)], // #1 Deep Emerald
    [Color(0xFF34D399), Color(0xFF059669)], // #2 Bright Emerald
    [Color(0xFF059669), Color(0xFF065F46)], // #3 Forest Green
    [Color(0xFF10B981), Color(0xFF0F766E)], // #4 Emerald-Teal
    [Color(0xFF6EE7B7), Color(0xFF059669)], // #5 Mint-Emerald
  ];

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _animController.forward();
  }

  @override
  void didUpdateWidget(covariant ProductUnitsBarChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.products != widget.products) {
      _animController.reset();
      _animController.forward();
    }
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  String _formatCurrency(num value) {
    return '₹${value.toStringAsFixed(2).replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (Match m) => '${m[1]},',
    )}';
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.products;
    if (list.isEmpty) {
      return SizedBox(
        height: widget.height,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.bar_chart_rounded, size: 36, color: Color(0xFF94A3B8)),
              ),
              const SizedBox(height: 12),
              Text(
                'No product sales data available for this range',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: const Color(0xFF94A3B8),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      );
    }

    int maxUnits = 0;
    for (final p in list) {
      final u = AppConstants.parseInt(p['total_units_sold'] ?? p['units_sold'], 0);
      if (u > maxUnits) maxUnits = u;
    }
    if (maxUnits <= 0) maxUnits = 10;

    return AnimatedBuilder(
      animation: _animController,
      builder: (context, child) {
        return SizedBox(
          height: widget.height,
          child: Column(
            children: [
              // Chart area with grid lines & progressive vertical bars
              Expanded(
                child: Stack(
                  children: [
                    // Horizontal reference grid lines
                    Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: List.generate(4, (index) {
                        return const Divider(
                          color: Color(0xFFF1F5F9),
                          thickness: 1.2,
                          height: 1,
                        );
                      }),
                    ),

                    // Row of 5 Progressive Green Bars
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: List.generate(list.length, (i) {
                        final item = list[i];
                        final name = item['product_name']?.toString() ?? 'Product';
                        final units = AppConstants.parseInt(item['total_units_sold'] ?? item['units_sold'], 0);
                        final sales = AppConstants.parseDouble(item['total_sales_value'] ?? item['sales_amount']);
                        final isHovered = _hoveredIndex == i;

                        // Progressive stagger animation per bar
                        final startInterval = (i * 0.10).clamp(0.0, 0.7);
                        final endInterval = (startInterval + 0.50).clamp(0.0, 1.0);
                        final barCurve = CurvedAnimation(
                          parent: _animController,
                          curve: Interval(startInterval, endInterval, curve: Curves.easeOutCubic),
                        );

                        final animatedHeightFactor = (units / maxUnits).clamp(0.06, 1.0) * barCurve.value;
                        final gradient = _emeraldGradients[i % _emeraldGradients.length];

                        return Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: MouseRegion(
                              onEnter: (_) => setState(() => _hoveredIndex = i),
                              onExit: (_) => setState(() => _hoveredIndex = null),
                              child: GestureDetector(
                                onTap: () {
                                  setState(() {
                                    _hoveredIndex = (_hoveredIndex == i) ? null : i;
                                  });
                                },
                                child: Stack(
                                  alignment: Alignment.bottomCenter,
                                  clipBehavior: Clip.none,
                                  children: [
                                    // Interactive Hover/Tap Tooltip
                                    if (isHovered)
                                      Positioned(
                                        bottom: (210 * animatedHeightFactor) + 20,
                                        child: AnimatedContainer(
                                          duration: const Duration(milliseconds: 150),
                                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF0F172A),
                                            borderRadius: BorderRadius.circular(10),
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black.withOpacity(0.2),
                                                blurRadius: 12,
                                                offset: const Offset(0, 4),
                                              ),
                                            ],
                                          ),
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts.inter(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: Colors.white,
                                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                '$units Units Sold',
                                                style: GoogleFonts.inter(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w800,
                                                  color: const Color(0xFF34D399),
                                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                              ),
                                              Text(
                                                _formatCurrency(sales),
                                                style: GoogleFonts.inter(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w600,
                                                  color: const Color(0xFF94A3B8),
                                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),

                                    // Bar Column with Units Sold Label
                                    Column(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        // Units sold value above bar
                                        Opacity(
                                          opacity: barCurve.value,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: isHovered
                                                  ? const Color(0xFFD1FAE5)
                                                  : const Color(0xFFF1F5F9),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              '$units',
                                              style: GoogleFonts.inter(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w800,
                                                color: isHovered
                                                    ? const Color(0xFF059669)
                                                    : const Color(0xFF1E293B),
                                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 6),

                                        // Animated Rising Green Bar
                                        Container(
                                          width: 46,
                                          height: (200 * animatedHeightFactor).clamp(6.0, 200.0),
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              begin: Alignment.topCenter,
                                              end: Alignment.bottomCenter,
                                              colors: gradient,
                                            ),
                                            borderRadius: const BorderRadius.vertical(
                                              top: Radius.circular(10),
                                            ),
                                            boxShadow: isHovered
                                                ? [
                                                    BoxShadow(
                                                      color: const Color(0xFF10B981).withOpacity(0.45),
                                                      blurRadius: 14,
                                                      offset: const Offset(0, 4),
                                                    ),
                                                  ]
                                                : [
                                                    BoxShadow(
                                                      color: const Color(0xFF10B981).withOpacity(0.18),
                                                      blurRadius: 6,
                                                      offset: const Offset(0, 2),
                                                    ),
                                                  ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Product Names & Values Row beneath bars
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: List.generate(list.length, (i) {
                  final item = list[i];
                  final name = item['product_name']?.toString() ?? 'Product';
                  final sales = AppConstants.parseDouble(item['total_sales_value'] ?? item['sales_amount']);
                  final isHovered = _hoveredIndex == i;

                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            name,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: isHovered ? FontWeight.w800 : FontWeight.w600,
                              color: isHovered ? const Color(0xFF0F172A) : const Color(0xFF475569),
                              height: 1.2,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _formatCurrency(sales),
                            style: GoogleFonts.inter(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF10B981),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ),
            ],
          ),
        );
      },
    );
  }
}
