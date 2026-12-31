import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../utils/currency.dart';
import '../utils/sales_commission_helpers.dart';

/// Interactive custom-painted Pie Chart visualizing each staff member's
/// commission contribution and percentage share.
class StaffCommissionPieChart extends StatefulWidget {
  const StaffCommissionPieChart({
    super.key,
    required this.slices,
    this.pieDiameter = 152,
    this.emptyMessage = 'No staff commission data for the selected date range',
  });

  final List<StaffCommissionPieSlice> slices;
  final double pieDiameter;
  final String emptyMessage;

  @override
  State<StaffCommissionPieChart> createState() =>
      _StaffCommissionPieChartState();
}

class _StaffCommissionPieChartState extends State<StaffCommissionPieChart>
    with SingleTickerProviderStateMixin {
  int? _hoveredIndex;
  late AnimationController _animController;
  late Animation<double> _progress;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    _progress = CurvedAnimation(
      parent: _animController,
      curve: Curves.easeOutCubic,
    );
    _animController.forward();
  }

  @override
  void didUpdateWidget(covariant StaffCommissionPieChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.slices != widget.slices) {
      if (_hoveredIndex != null && _hoveredIndex! >= widget.slices.length) {
        _hoveredIndex = null;
      }
      _animController.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  int? _hitTestSlice(Offset localPos, double diameter) {
    final total = widget.slices.fold<double>(0.0, (s, e) => s + e.amount);
    if (total <= 0) return null;

    final center = Offset(diameter / 2, diameter / 2);
    final dx = localPos.dx - center.dx;
    final dy = localPos.dy - center.dy;
    final radius = (diameter / 2) - 4;
    if (dx * dx + dy * dy > radius * radius) return null;

    var angle = math.atan2(dy, dx) + (math.pi / 2);
    if (angle < 0) angle += 2 * math.pi;

    var cumulative = 0.0;
    for (var i = 0; i < widget.slices.length; i++) {
      final sweep = (widget.slices[i].amount / total) * 2 * math.pi;
      if (angle >= cumulative && angle < cumulative + sweep) {
        return i;
      }
      cumulative += sweep;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.slices.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(
                color: Color(0xFFF1F5F9),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.pie_chart_outline_rounded,
                size: 22,
                color: AppConstants.posTextLight,
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Text(
                widget.emptyMessage,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  color: AppConstants.posTextMedium,
                  fontWeight: FontWeight.w500,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
      );
    }

    final activeSlice = (_hoveredIndex != null &&
            _hoveredIndex! >= 0 &&
            _hoveredIndex! < widget.slices.length)
        ? widget.slices[_hoveredIndex!]
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final stackVertical = constraints.maxWidth < 360;
        final pieWidget = Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MouseRegion(
              onHover: (event) {
                final idx = _hitTestSlice(
                  event.localPosition,
                  widget.pieDiameter,
                );
                if (idx != _hoveredIndex) {
                  setState(() => _hoveredIndex = idx);
                }
              },
              onExit: (_) {
                if (_hoveredIndex != null) {
                  setState(() => _hoveredIndex = null);
                }
              },
              child: GestureDetector(
                onTapDown: (details) {
                  final idx = _hitTestSlice(
                    details.localPosition,
                    widget.pieDiameter,
                  );
                  setState(() {
                    _hoveredIndex = (_hoveredIndex == idx) ? null : idx;
                  });
                },
                child: SizedBox(
                  width: widget.pieDiameter,
                  height: widget.pieDiameter,
                  child: AnimatedBuilder(
                    animation: _progress,
                    builder: (_, __) {
                      return CustomPaint(
                        size: Size(widget.pieDiameter, widget.pieDiameter),
                        painter: _StaffPiePainter(
                          slices: widget.slices,
                          progress: _progress.value,
                          hoveredIndex: _hoveredIndex,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            if (activeSlice != null) ...[
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF172033),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${activeSlice.staffName}: ${formatCurrency(activeSlice.amount)} (${activeSlice.percentage.toStringAsFixed(1)}%)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ],
        );

        final legendWidget = _buildLegendList();

        if (stackVertical) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              pieWidget,
              const SizedBox(height: 12),
              legendWidget,
            ],
          );
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            pieWidget,
            const SizedBox(width: 16),
            Expanded(child: legendWidget),
          ],
        );
      },
    );
  }

  Widget _buildLegendList() {
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 170),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < widget.slices.length; i++)
              _PieLegendRow(
                slice: widget.slices[i],
                isHighlighted: _hoveredIndex == i,
                onTap: () {
                  setState(() {
                    _hoveredIndex = (_hoveredIndex == i) ? null : i;
                  });
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _PieLegendRow extends StatelessWidget {
  const _PieLegendRow({
    required this.slice,
    required this.isHighlighted,
    required this.onTap,
  });

  final StaffCommissionPieSlice slice;
  final bool isHighlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: isHighlighted ? AppConstants.posGreenLight : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: slice.color,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                slice.staffName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: isHighlighted ? FontWeight.w700 : FontWeight.w600,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              formatCurrency(slice.amount),
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: AppConstants.posGreenDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 44,
              child: Text(
                '${slice.percentage.toStringAsFixed(1)}%',
                textAlign: TextAlign.right,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StaffPiePainter extends CustomPainter {
  _StaffPiePainter({
    required this.slices,
    required this.progress,
    this.hoveredIndex,
  });

  final List<StaffCommissionPieSlice> slices;
  final double progress;
  final int? hoveredIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final total = slices.fold<double>(0.0, (s, e) => s + e.amount);
    if (slices.isEmpty || total <= 0) return;

    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = math.min(size.width, size.height) / 2 - 6;

    var startAngle = -math.pi / 2;
    final maxSweep = 2 * math.pi * progress;
    var drawn = 0.0;

    final dividerPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;

    for (var i = 0; i < slices.length; i++) {
      if (drawn >= maxSweep) break;
      final fullSweep = (slices[i].amount / total) * 2 * math.pi;
      final sweep = math.min(fullSweep, maxSweep - drawn);
      final isHovered = hoveredIndex == i;
      final r = isHovered ? baseRadius + 4 : baseRadius;
      final rect = Rect.fromCircle(center: center, radius: r);

      final fillPaint = Paint()
        ..color = slices[i].color
        ..style = PaintingStyle.fill;

      canvas.drawArc(rect, startAngle, sweep, true, fillPaint);
      if (slices.length > 1) {
        canvas.drawArc(rect, startAngle, sweep, true, dividerPaint);
      }

      startAngle += sweep;
      drawn += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _StaffPiePainter oldDelegate) {
    return oldDelegate.slices != slices ||
        oldDelegate.progress != progress ||
        oldDelegate.hoveredIndex != hoveredIndex;
  }
}
