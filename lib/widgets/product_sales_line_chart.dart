import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class ProductSalesLineChart extends StatefulWidget {
  final List<Map<String, dynamic>> dailyTrend; // [{ date, formatted_date, total_sales, products }]
  final double height;

  const ProductSalesLineChart({
    super.key,
    required this.dailyTrend,
    this.height = 180,
  });

  @override
  State<ProductSalesLineChart> createState() => _ProductSalesLineChartState();
}

class _ProductSalesLineChartState extends State<ProductSalesLineChart> {
  int? _hoveredIndex;

  String _formatCurrency(num value) {
    return '₹${value.toStringAsFixed(2).replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (Match m) => '${m[1]},',
    )}';
  }

  @override
  Widget build(BuildContext context) {
    final trend = widget.dailyTrend;
    if (trend.isEmpty) {
      return SizedBox(
        height: widget.height,
        child: Center(
          child: Text(
            'No trend data available for this range',
            style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF94A3B8)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      );
    }

    double maxVal = 0.0;
    for (final d in trend) {
      final s = (d['total_sales'] as num?)?.toDouble() ?? 0.0;
      if (s > maxVal) maxVal = s;
    }
    if (maxVal <= 0) maxVal = 1000.0;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 1000),
      curve: Curves.easeOutCubic,
      builder: (context, animValue, child) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            final chartHeight = widget.height - 30;

            return SizedBox(
              height: widget.height,
              width: width,
              child: Stack(
                children: [
                  // Grid & Line Chart Painter
                  CustomPaint(
                    size: Size(width, chartHeight),
                    painter: _SalesLineChartPainter(
                      data: trend,
                      maxValue: maxVal,
                      animProgress: animValue,
                      lineColor: const Color(0xFF10B981),
                      fillColor: const Color(0xFF10B981).withOpacity(0.12),
                      gridColor: const Color(0xFFF1F5F9),
                    ),
                  ),

                  // Interactive hit regions for tooltips
                  Positioned.fill(
                    bottom: 30,
                    child: Row(
                      children: List.generate(trend.length, (i) {
                        return Expanded(
                          child: MouseRegion(
                            onEnter: (_) => setState(() => _hoveredIndex = i),
                            onExit: (_) => setState(() => _hoveredIndex = null),
                            child: GestureDetector(
                              onTap: () {
                                setState(() {
                                  _hoveredIndex = (_hoveredIndex == i) ? null : i;
                                });
                              },
                              behavior: HitTestBehavior.opaque,
                              child: const SizedBox.expand(),
                            ),
                          ),
                        );
                      }),
                    ),
                  ),

                  // Hover Tooltip
                  if (_hoveredIndex != null && _hoveredIndex! < trend.length) ...[
                    _buildTooltip(
                      index: _hoveredIndex!,
                      totalCount: trend.length,
                      width: width,
                      item: trend[_hoveredIndex!],
                    ),
                  ],

                  // X-Axis Date Labels
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    height: 24,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: _buildXAxisLabels(trend),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  List<Widget> _buildXAxisLabels(List<Map<String, dynamic>> trend) {
    if (trend.isEmpty) return [];

    final count = trend.length;
    final step = (count <= 7) ? 1 : (count / 6).ceil();

    return List.generate(count, (i) {
      final shouldShow = (i == 0 || i == count - 1 || i % step == 0);
      final label = trend[i]['formatted_date']?.toString() ?? '';
      final isHovered = _hoveredIndex == i;

      return Text(
        shouldShow ? label : '',
        style: GoogleFonts.inter(
          fontSize: 10,
          fontWeight: isHovered ? FontWeight.w800 : FontWeight.w600,
          color: isHovered ? const Color(0xFF10B981) : const Color(0xFF94A3B8),
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      );
    });
  }

  Widget _buildTooltip({
    required int index,
    required int totalCount,
    required double width,
    required Map<String, dynamic> item,
  }) {
    final stepX = totalCount > 1 ? width / (totalCount - 1) : width / 2;
    final posX = (totalCount > 1 ? index * stepX : width / 2).clamp(50.0, width - 50.0);
    final sales = (item['total_sales'] as num?)?.toDouble() ?? 0.0;
    final date = item['formatted_date']?.toString() ?? '';

    return Positioned(
      left: posX - 50,
      top: 0,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.18),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              date,
              style: GoogleFonts.inter(
                fontSize: 10,
                color: const Color(0xFF94A3B8),
                fontWeight: FontWeight.w500,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            Text(
              _formatCurrency(sales),
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF34D399),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      ),
    );
  }
}

class _SalesLineChartPainter extends CustomPainter {
  final List<Map<String, dynamic>> data;
  final double maxValue;
  final double animProgress;
  final Color lineColor;
  final Color fillColor;
  final Color gridColor;

  _SalesLineChartPainter({
    required this.data,
    required this.maxValue,
    required this.animProgress,
    required this.lineColor,
    required this.fillColor,
    required this.gridColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1.0;

    // Draw horizontal grid lines
    const gridLines = 3;
    for (int i = 0; i <= gridLines; i++) {
      final y = size.height * (i / gridLines);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    if (data.isEmpty) return;

    final count = data.length;
    final stepX = count > 1 ? size.width / (count - 1) : size.width / 2;

    final points = <Offset>[];
    for (int i = 0; i < count; i++) {
      final val = (data[i]['total_sales'] as num?)?.toDouble() ?? 0.0;
      final normalizedY = (val / maxValue).clamp(0.0, 1.0);
      final y = size.height - (normalizedY * size.height * 0.85 * animProgress) - 6;
      final x = count > 1 ? i * stepX : size.width / 2;
      points.add(Offset(x, y));
    }

    if (points.length < 2) {
      final dotPaint = Paint()..color = lineColor;
      for (final pt in points) {
        canvas.drawCircle(pt, 4, dotPaint);
      }
      return;
    }

    // Build smooth cubic bezier curve
    final path = Path();
    final fillPath = Path();

    path.moveTo(points[0].dx, points[0].dy);
    fillPath.moveTo(points[0].dx, size.height);
    fillPath.lineTo(points[0].dx, points[0].dy);

    for (int i = 0; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      final controlPoint1 = Offset(p0.dx + (p1.dx - p0.dx) / 2, p0.dy);
      final controlPoint2 = Offset(p0.dx + (p1.dx - p0.dx) / 2, p1.dy);

      path.cubicTo(
        controlPoint1.dx, controlPoint1.dy,
        controlPoint2.dx, controlPoint2.dy,
        p1.dx, p1.dy,
      );

      fillPath.cubicTo(
        controlPoint1.dx, controlPoint1.dy,
        controlPoint2.dx, controlPoint2.dy,
        p1.dx, p1.dy,
      );
    }

    fillPath.lineTo(points.last.dx, size.height);
    fillPath.close();

    // Fill Gradient
    final fillGradient = LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        fillColor,
        fillColor.withOpacity(0.0),
      ],
    );

    final fillPaint = Paint()
      ..shader = fillGradient.createShader(Rect.fromLTWH(0, 0, size.width, size.height))
      ..style = PaintingStyle.fill;

    canvas.drawPath(fillPath, fillPaint);

    // Stroke Path
    final strokePaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(path, strokePaint);

    // Draw Points
    final dotBgPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final dotBorderPaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;

    for (final pt in points) {
      canvas.drawCircle(pt, 3.5, dotBgPaint);
      canvas.drawCircle(pt, 3.5, dotBorderPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SalesLineChartPainter oldDelegate) {
    return oldDelegate.animProgress != animProgress ||
        oldDelegate.data != data ||
        oldDelegate.maxValue != maxValue;
  }
}
