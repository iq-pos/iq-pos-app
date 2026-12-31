import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/dashboard_model.dart';

// ══════════════════════════════════════════════════════
//  SALES LINE CHART
//  Single-series revenue trend, painted directly so the app
//  keeps its dependency-free build. One series → no legend
//  (the card title names it), hairline grid, one direct label
//  on the peak, and everything else on the hover layer.
// ══════════════════════════════════════════════════════

class SalesLineChart extends StatefulWidget {
  final List<SalesTrendPoint> series;

  /// Plot height, excluding the x-axis label band underneath it.
  final double plotHeight;

  const SalesLineChart({
    super.key,
    required this.series,
    this.plotHeight = 220,
  });

  @override
  State<SalesLineChart> createState() => _SalesLineChartState();
}

class _SalesLineChartState extends State<SalesLineChart> {
  /// Index of the point under the pointer, or null when not hovering.
  int? _activeIndex;

  static const double _xAxisBand = 26;
  static const EdgeInsets _plotPadding = EdgeInsets.only(left: 52, right: 16, top: 20, bottom: 0);

  /// Nearest data point to a pointer at [localX], or null when off-plot.
  ///
  /// The width comes from the laid-out render box rather than a LayoutBuilder:
  /// a LayoutBuilder here would make the chart unmeasurable, and the dashboard
  /// puts it inside an IntrinsicHeight row.
  int? _indexAt(double localX) {
    final width = context.size?.width;
    if (width == null || widget.series.isEmpty) return null;

    final plotWidth = width - _plotPadding.horizontal;
    if (plotWidth <= 0) return null;

    final relative = localX - _plotPadding.left;
    if (widget.series.length == 1) return 0;

    final step = plotWidth / (widget.series.length - 1);
    final index = (relative / step).round();
    return index.clamp(0, widget.series.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.series.isEmpty) {
      return SizedBox(
        height: widget.plotHeight + _xAxisBand,
        child: Center(
          child: Text(
            'No sales data for this period',
            style: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      );
    }

    return MouseRegion(
      onHover: (event) => setState(() => _activeIndex = _indexAt(event.localPosition.dx)),
      onExit: (_) => setState(() => _activeIndex = null),
      child: GestureDetector(
        // Touch gets the same read-out as hover, with the whole plot as the
        // hit area rather than the 8px markers.
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => setState(() => _activeIndex = _indexAt(d.localPosition.dx)),
        onHorizontalDragUpdate: (d) =>
            setState(() => _activeIndex = _indexAt(d.localPosition.dx)),
        onHorizontalDragEnd: (_) => setState(() => _activeIndex = null),
        child: SizedBox(
          // Height covers plot + axis band so the card never nests a scrollbar.
          height: widget.plotHeight + _xAxisBand,
          width: double.infinity,
          child: CustomPaint(
            painter: _SalesLineChartPainter(
              series: widget.series,
              activeIndex: _activeIndex,
              padding: _plotPadding,
              xAxisBand: _xAxisBand,
            ),
          ),
        ),
      ),
    );
  }
}

class _SalesLineChartPainter extends CustomPainter {
  final List<SalesTrendPoint> series;
  final int? activeIndex;
  final EdgeInsets padding;
  final double xAxisBand;

  _SalesLineChartPainter({
    required this.series,
    required this.activeIndex,
    required this.padding,
    required this.xAxisBand,
  });

  // Recessive chrome: one shade off the surface, solid hairlines.
  static const Color _grid = Color(0xFFF1F5F9);
  static const Color _axisText = Color(0xFF94A3B8);
  static const Color _line = AppConstants.posGreen;

  @override
  void paint(Canvas canvas, Size size) {
    final plotRect = Rect.fromLTRB(
      padding.left,
      padding.top,
      size.width - padding.right,
      size.height - xAxisBand,
    );

    if (plotRect.width <= 0 || plotRect.height <= 0) return;

    final maxValue = _niceMax(series.fold<double>(0, (m, p) => math.max(m, p.revenue)));

    _paintGrid(canvas, plotRect, maxValue);

    final points = _plotPoints(plotRect, maxValue);
    _paintArea(canvas, plotRect, points);
    _paintLine(canvas, points);
    _paintMarkers(canvas, points);
    _paintXLabels(canvas, plotRect, points);
    _paintPeakLabel(canvas, plotRect, points);

    if (activeIndex != null && activeIndex! < points.length) {
      _paintHoverLayer(canvas, size, plotRect, points, activeIndex!);
    }
  }

  /// Round the axis maximum up to a readable step so ticks land on round money.
  double _niceMax(double rawMax) {
    if (rawMax <= 0) return 100;
    final magnitude = math.pow(10, (math.log(rawMax) / math.ln10).floor()).toDouble();
    final normalized = rawMax / magnitude;
    final stepped = normalized <= 1
        ? 1.0
        : normalized <= 2
            ? 2.0
            : normalized <= 5
                ? 5.0
                : 10.0;
    return stepped * magnitude;
  }

  List<Offset> _plotPoints(Rect plot, double maxValue) {
    final step = series.length == 1 ? 0.0 : plot.width / (series.length - 1);

    return List<Offset>.generate(series.length, (i) {
      final x = series.length == 1 ? plot.center.dx : plot.left + (step * i);
      final ratio = maxValue == 0 ? 0.0 : (series[i].revenue / maxValue).clamp(0.0, 1.0);
      final y = plot.bottom - (plot.height * ratio);
      return Offset(x, y);
    });
  }

  void _paintGrid(Canvas canvas, Rect plot, double maxValue) {
    final gridPaint = Paint()
      ..color = _grid
      ..strokeWidth = 1;

    const divisions = 4;
    for (int i = 0; i <= divisions; i++) {
      final y = plot.bottom - (plot.height / divisions) * i;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);

      _drawText(
        canvas,
        _compactMoney(maxValue / divisions * i),
        Offset(plot.left - 10, y),
        style: GoogleFonts.inter(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: _axisText,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        alignRight: true,
        centerVertically: true,
      );
    }
  }

  void _paintArea(Canvas canvas, Rect plot, List<Offset> points) {
    if (points.length < 2) return;

    final path = Path()..moveTo(points.first.dx, plot.bottom);
    for (final point in points) {
      path.lineTo(point.dx, point.dy);
    }
    path
      ..lineTo(points.last.dx, plot.bottom)
      ..close();

    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            _line.withValues(alpha: 0.18),
            _line.withValues(alpha: 0.01),
          ],
        ).createShader(plot),
    );
  }

  void _paintLine(Canvas canvas, List<Offset> points) {
    if (points.isEmpty) return;

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (int i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, points[i].dy);
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = _line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  void _paintMarkers(Canvas canvas, List<Offset> points) {
    // 8px marker on a 2px surface ring, so overlapping marks stay separable.
    final ring = Paint()..color = Colors.white;
    final fill = Paint()..color = _line;

    for (final point in points) {
      canvas.drawCircle(point, 5, ring);
      canvas.drawCircle(point, 3, fill);
    }
  }

  void _paintXLabels(Canvas canvas, Rect plot, List<Offset> points) {
    for (int i = 0; i < points.length; i++) {
      final isActive = activeIndex == i;
      _drawText(
        canvas,
        series[i].label,
        Offset(points[i].dx, plot.bottom + 9),
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
          color: isActive ? AppConstants.posTextDark : _axisText,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        centerHorizontally: true,
      );
    }
  }

  /// One direct label, on the peak — the axis and the hover layer carry the rest.
  void _paintPeakLabel(Canvas canvas, Rect plot, List<Offset> points) {
    if (activeIndex != null || series.length < 2) return;

    int peak = 0;
    for (int i = 1; i < series.length; i++) {
      if (series[i].revenue > series[peak].revenue) peak = i;
    }
    if (series[peak].revenue <= 0) return;

    final anchor = points[peak];
    _drawText(
      canvas,
      _compactMoney(series[peak].revenue),
      Offset(anchor.dx, math.max(plot.top - 4, anchor.dy - 18)),
      style: GoogleFonts.inter(
        fontSize: 11,
        fontWeight: FontWeight.w800,
        color: AppConstants.posTextDark,
      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      centerHorizontally: true,
    );
  }

  void _paintHoverLayer(Canvas canvas, Size size, Rect plot, List<Offset> points, int index) {
    final anchor = points[index];

    // Crosshair
    canvas.drawLine(
      Offset(anchor.dx, plot.top),
      Offset(anchor.dx, plot.bottom),
      Paint()
        ..color = _line.withValues(alpha: 0.35)
        ..strokeWidth = 1,
    );

    // Emphasised marker
    canvas.drawCircle(anchor, 7, Paint()..color = Colors.white);
    canvas.drawCircle(anchor, 5, Paint()..color = _line);

    final point = series[index];
    final title = point.subLabel.isNotEmpty ? point.subLabel : point.label;
    final valueLine = '₹${point.revenue.toStringAsFixed(2)}';
    final ordersLine = '${point.orders} ${point.orders == 1 ? 'order' : 'orders'}';

    final titlePainter = _textPainter(
      title,
      GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w600, color: const Color(0xFFCBD5E1)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
    );
    final valuePainter = _textPainter(
      valueLine,
      GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w800, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
    );
    final ordersPainter = _textPainter(
      ordersLine,
      GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w500, color: const Color(0xFF94A3B8)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
    );

    const tooltipPadding = 10.0;
    final tooltipWidth = math.max(
          titlePainter.width,
          math.max(valuePainter.width, ordersPainter.width),
        ) +
        tooltipPadding * 2;
    final tooltipHeight =
        titlePainter.height + valuePainter.height + ordersPainter.height + tooltipPadding * 2 + 4;

    // Keep the tooltip inside the plot, flipping above/below and left/right.
    double left = anchor.dx + 14;
    if (left + tooltipWidth > size.width) left = anchor.dx - tooltipWidth - 14;
    left = left.clamp(0.0, math.max(0.0, size.width - tooltipWidth));

    double top = anchor.dy - tooltipHeight - 12;
    if (top < 0) top = anchor.dy + 12;
    top = top.clamp(0.0, math.max(0.0, size.height - tooltipHeight));

    final tooltipRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, tooltipWidth, tooltipHeight),
      const Radius.circular(10),
    );

    canvas.drawRRect(tooltipRect, Paint()..color = const Color(0xFF1E293B));

    titlePainter.paint(canvas, Offset(left + tooltipPadding, top + tooltipPadding));
    valuePainter.paint(
      canvas,
      Offset(left + tooltipPadding, top + tooltipPadding + titlePainter.height + 2),
    );
    ordersPainter.paint(
      canvas,
      Offset(
        left + tooltipPadding,
        top + tooltipPadding + titlePainter.height + valuePainter.height + 4,
      ),
    );
  }

  // ── Text helpers ──────────────────────────────────────────

  TextPainter _textPainter(String text, TextStyle style) {
    return TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
    )..layout();
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset anchor, {
    required TextStyle style,
    bool alignRight = false,
    bool centerHorizontally = false,
    bool centerVertically = false,
  }) {
    final painter = _textPainter(text, style);
    var dx = anchor.dx;
    var dy = anchor.dy;

    if (alignRight) dx -= painter.width;
    if (centerHorizontally) dx -= painter.width / 2;
    if (centerVertically) dy -= painter.height / 2;

    painter.paint(canvas, Offset(dx, dy));
  }

  /// Axis ticks stay short: ₹0, ₹850, ₹1.2k, ₹3.4M.
  String _compactMoney(double value) {
    if (value >= 1000000) return '₹${(value / 1000000).toStringAsFixed(1)}M';
    if (value >= 1000) return '₹${(value / 1000).toStringAsFixed(1)}k';
    if (value >= 100) return '₹${value.toStringAsFixed(0)}';
    return '₹${value.toStringAsFixed(value == value.roundToDouble() ? 0 : 1)}';
  }

  @override
  bool shouldRepaint(covariant _SalesLineChartPainter old) {
    return old.series != series || old.activeIndex != activeIndex;
  }
}
