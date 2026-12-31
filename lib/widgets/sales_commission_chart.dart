import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../utils/currency.dart';

/// Single data point rendered in [SalesCommissionComboChart].
class CommissionChartPoint {
  final String label;
  final double amount;
  final double percentage;
  final String? secondaryHint;

  const CommissionChartPoint({
    required this.label,
    required this.amount,
    required this.percentage,
    this.secondaryHint,
  });
}

/// Dual-axis combo Bar + Line chart matching the Sales Commission design spec:
/// - Left Y-axis: Commission Amount in currency (`₹`) rendered as rounded bars (`#4ADE80`)
/// - Right Y1-axis: Commission `%` rendered as a smooth green line + dots (`#86EFAC`)
/// - Interactive hover & tap tooltip (`#172033`)
class SalesCommissionComboChart extends StatefulWidget {
  final List<CommissionChartPoint> points;
  final double height;
  final String emptyMessage;
  final double barMaxWidth;

  const SalesCommissionComboChart({
    super.key,
    required this.points,
    this.height = 220,
    this.emptyMessage = 'No commission data for the selected range',
    this.barMaxWidth = 55,
  });

  @override
  State<SalesCommissionComboChart> createState() =>
      _SalesCommissionComboChartState();
}

class _SalesCommissionComboChartState extends State<SalesCommissionComboChart> {
  int? _activeIndex;

  static const double _leftAxisWidth = 56;
  static const double _rightAxisWidth = 50;
  static const double _topPadding = 16;
  static const double _bottomLabelHeight = 28;

  int? _indexForOffset(double localX, double totalWidth) {
    if (widget.points.isEmpty) return null;
    final plotWidth = totalWidth - _leftAxisWidth - _rightAxisWidth;
    if (plotWidth <= 0) return null;
    final rel = localX - _leftAxisWidth;
    if (rel < 0 || rel > plotWidth) return null;
    final slotWidth = plotWidth / widget.points.length;
    return (rel / slotWidth).floor().clamp(0, widget.points.length - 1);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.points.isEmpty) {
      return SizedBox(
        height: widget.height,
        child: Center(
          child: Text(
            widget.emptyMessage,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              color: const Color(0xFF64748B),
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 520.0;

        return MouseRegion(
          onHover: (e) {
            final idx = _indexForOffset(e.localPosition.dx, width);
            if (idx != _activeIndex) setState(() => _activeIndex = idx);
          },
          onExit: (_) {
            if (_activeIndex != null) setState(() => _activeIndex = null);
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) {
              final idx = _indexForOffset(d.localPosition.dx, width);
              setState(() => _activeIndex = (_activeIndex == idx) ? null : idx);
            },
            child: SizedBox(
              width: width,
              height: widget.height,
              child: CustomPaint(
                painter: _ComboChartPainter(
                  points: widget.points,
                  activeIndex: _activeIndex,
                  leftAxisWidth: _leftAxisWidth,
                  rightAxisWidth: _rightAxisWidth,
                  topPadding: _topPadding,
                  bottomLabelHeight: _bottomLabelHeight,
                  barMaxWidth: widget.barMaxWidth,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ComboChartPainter extends CustomPainter {
  final List<CommissionChartPoint> points;
  final int? activeIndex;
  final double leftAxisWidth;
  final double rightAxisWidth;
  final double topPadding;
  final double bottomLabelHeight;
  final double barMaxWidth;

  _ComboChartPainter({
    required this.points,
    required this.activeIndex,
    required this.leftAxisWidth,
    required this.rightAxisWidth,
    required this.topPadding,
    required this.bottomLabelHeight,
    required this.barMaxWidth,
  });

  static const Color _gridColor = Color(0xFFE5E7EB);
  static const Color _verticalGridColor = Color(0xFFEDF0F4);
  static const Color _axisTextColor = Color(0xFF64748B);
  static const Color _barColor = Color(0xFF4ADE80);
  static const Color _barHoverColor = Color(0xFF16A34A);
  static const Color _lineColor = Color(0xFF86EFAC);

  @override
  void paint(Canvas canvas, Size size) {
    final plotRect = Rect.fromLTRB(
      leftAxisWidth,
      topPadding,
      size.width - rightAxisWidth,
      size.height - bottomLabelHeight,
    );
    if (plotRect.width <= 12 || plotRect.height <= 12) return;

    final rawMaxAmt = points.fold<double>(0.0, (m, p) => math.max(m, p.amount));
    final maxAmount = _niceMaxAmount(rawMaxAmt);

    final rawMaxPct =
        points.fold<double>(0.0, (m, p) => math.max(m, p.percentage));
    final maxPct = _niceMaxPercentage(rawMaxPct);

    _paintGridAndAxes(canvas, plotRect, maxAmount, maxPct);

    final slotWidth = plotRect.width / points.length;
    final barWidth = math.min(barMaxWidth, math.max(10.0, slotWidth * 0.56));
    final linePoints = <Offset>[];

    final vGridPaint = Paint()
      ..color = _verticalGridColor
      ..strokeWidth = 1;

    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final centerX = plotRect.left + slotWidth * (i + 0.5);

      canvas.drawLine(
        Offset(centerX, plotRect.top),
        Offset(centerX, plotRect.bottom),
        vGridPaint,
      );

      final barRatio = maxAmount > 0 ? (p.amount / maxAmount).clamp(0.0, 1.0) : 0.0;
      final barHeight = barRatio * plotRect.height;
      if (barHeight > 0.5) {
        final barRect = RRect.fromRectAndCorners(
          Rect.fromLTWH(
            centerX - barWidth / 2,
            plotRect.bottom - barHeight,
            barWidth,
            barHeight,
          ),
          topLeft: const Radius.circular(5),
          topRight: const Radius.circular(5),
        );
        canvas.drawRRect(
          barRect,
          Paint()..color = activeIndex == i ? _barHoverColor : _barColor,
        );
      }

      final pctRatio = maxPct > 0 ? (p.percentage / maxPct).clamp(0.0, 1.0) : 0.0;
      final lineY = plotRect.bottom - pctRatio * plotRect.height;
      linePoints.add(Offset(centerX, lineY));

      // X-axis label (skip intermediate labels cleanly if dense)
      final maxVisible = math.max(2, (plotRect.width / 56).floor());
      final step = points.length <= maxVisible
          ? 1
          : (points.length / maxVisible).ceil();
      final showLabel = i % step == 0 || i == points.length - 1;
      if (showLabel) {
        _drawText(
          canvas,
          p.label,
          Offset(centerX, plotRect.bottom + 6),
          maxWidth: math.max(46, slotWidth * step - 4),
          align: TextAlign.center,
          centerHorizontally: true,
          color: activeIndex == i ? const Color(0xFF172033) : _axisTextColor,
          fontWeight: activeIndex == i ? FontWeight.w700 : FontWeight.w500,
        );
      }
    }

    // Draw percentage line & points
    if (linePoints.length >= 2) {
      final linePath = Path()..moveTo(linePoints.first.dx, linePoints.first.dy);
      for (var i = 0; i < linePoints.length - 1; i++) {
        final curr = linePoints[i];
        final next = linePoints[i + 1];
        final midX = (curr.dx + next.dx) / 2;
        linePath.cubicTo(midX, curr.dy, midX, next.dy, next.dx, next.dy);
      }
      canvas.drawPath(
        linePath,
        Paint()
          ..color = _lineColor
          ..strokeWidth = 2.2
          ..style = PaintingStyle.stroke,
      );
    }

    for (var i = 0; i < linePoints.length; i++) {
      final pt = linePoints[i];
      final radius = activeIndex == i ? 6.5 : 5.0;
      canvas.drawCircle(
        pt,
        radius,
        Paint()..color = activeIndex == i ? const Color(0xFF16A34A) : _lineColor,
      );
      canvas.drawCircle(
        pt,
        radius - 2,
        Paint()..color = Colors.white.withValues(alpha: 0.7),
      );
    }

    if (activeIndex != null &&
        activeIndex! >= 0 &&
        activeIndex! < points.length) {
      _paintTooltip(
        canvas,
        size,
        plotRect,
        points[activeIndex!],
        linePoints[activeIndex!].dx,
      );
    }
  }

  void _paintGridAndAxes(
    Canvas canvas,
    Rect plotRect,
    double maxAmount,
    double maxPct,
  ) {
    const ticks = 4;
    final hPaint = Paint()
      ..color = _gridColor
      ..strokeWidth = 1;

    for (var i = 0; i <= ticks; i++) {
      final ratio = i / ticks;
      final y = plotRect.bottom - ratio * plotRect.height;

      canvas.drawLine(
        Offset(plotRect.left, y),
        Offset(plotRect.right, y),
        hPaint,
      );

      final amtVal = maxAmount * ratio;
      final amtLabel = amtVal >= 1000
          ? '₹${(amtVal / 1000).toStringAsFixed(amtVal % 1000 == 0 ? 0 : 1)}k'
          : '₹${amtVal.toStringAsFixed(amtVal == amtVal.roundToDouble() ? 0 : 1)}';
      _drawText(
        canvas,
        amtLabel,
        Offset(plotRect.left - 8, y - 7),
        maxWidth: leftAxisWidth - 10,
        align: TextAlign.right,
        anchorRight: true,
        color: _axisTextColor,
      );

      final pctVal = maxPct * ratio;
      final pctLabel = '${pctVal.toStringAsFixed(2)}%';
      _drawText(
        canvas,
        pctLabel,
        Offset(plotRect.right + 6, y - 7),
        maxWidth: rightAxisWidth - 8,
        align: TextAlign.left,
        color: _axisTextColor,
      );
    }
  }

  void _paintTooltip(
    Canvas canvas,
    Size size,
    Rect plotRect,
    CommissionChartPoint point,
    double anchorX,
  ) {
    final guidePaint = Paint()
      ..color = const Color(0xFF16A34A).withValues(alpha: 0.35)
      ..strokeWidth = 1.2;
    canvas.drawLine(
      Offset(anchorX, plotRect.top),
      Offset(anchorX, plotRect.bottom),
      guidePaint,
    );

    final lines = [
      point.label,
      'Amount: ${formatCurrency(point.amount)}',
      'Share/Rate: ${point.percentage.toStringAsFixed(2)}%',
      if (point.secondaryHint != null && point.secondaryHint!.isNotEmpty)
        point.secondaryHint!,
    ];

    final painter = TextPainter(
      text: TextSpan(
        style: GoogleFonts.inter(
          fontSize: 11.5,
          height: 1.4,
          color: Colors.white,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        children: [
          TextSpan(
            text: '${lines.first}\n',
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF86EFAC),
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          TextSpan(text: lines.skip(1).join('\n')),
        ],
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 190);

    const pad = EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    final boxWidth = painter.width + pad.horizontal;
    final boxHeight = painter.height + pad.vertical;

    var left = anchorX - boxWidth / 2;
    if (left < 4) left = 4;
    if (left + boxWidth > size.width - 4) {
      left = math.max(4, size.width - boxWidth - 4);
    }
    final top = math.max(4.0, plotRect.top + 4);

    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, boxWidth, boxHeight),
      const Radius.circular(10),
    );
    canvas.drawRRect(rrect, Paint()..color = const Color(0xFF172033));
    painter.paint(canvas, Offset(left + pad.left, top + pad.top));
  }

  void _drawText(
    Canvas canvas,
    String text,
    Offset offset, {
    required double maxWidth,
    required TextAlign align,
    bool centerHorizontally = false,
    bool anchorRight = false,
    Color color = _axisTextColor,
    FontWeight fontWeight = FontWeight.w500,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: GoogleFonts.inter(
          fontSize: 11.5,
          fontWeight: fontWeight,
          color: color,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
      textAlign: align,
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxWidth);

    var dx = offset.dx;
    if (centerHorizontally) {
      dx -= tp.width / 2;
    } else if (anchorRight) {
      dx -= tp.width;
    }
    tp.paint(canvas, Offset(dx, offset.dy));
  }

  double _niceMaxAmount(double raw) {
    if (raw <= 0) return 20.0;
    final exp = (math.log(raw) / math.ln10).floor();
    final mag = math.pow(10, exp).toDouble();
    final norm = raw / mag;
    final step = norm <= 1
        ? 1.0
        : norm <= 2
            ? 2.0
            : norm <= 5
                ? 5.0
                : 10.0;
    return step * mag;
  }

  double _niceMaxPercentage(double raw) {
    if (raw <= 0) return 1.0;
    if (raw <= 1) return 1.0;
    if (raw <= 5) return 5.0;
    if (raw <= 10) return 10.0;
    if (raw <= 25) return 25.0;
    if (raw <= 50) return 50.0;
    return 100.0;
  }

  @override
  bool shouldRepaint(covariant _ComboChartPainter oldDelegate) {
    return oldDelegate.points != points || oldDelegate.activeIndex != activeIndex;
  }
}
