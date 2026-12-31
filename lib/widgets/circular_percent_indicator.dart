import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class CircularPercentIndicator extends StatelessWidget {
  final double percentage; // 0.0 to 100.0
  final double radius;
  final double strokeWidth;
  final Color progressColor;
  final Color backgroundColor;
  final Duration animationDuration;
  final TextStyle? textStyle;

  const CircularPercentIndicator({
    super.key,
    required this.percentage,
    this.radius = 26.0,
    this.strokeWidth = 4.5,
    this.progressColor = const Color(0xFF10B981),
    this.backgroundColor = const Color(0xFFE2E8F0),
    this.animationDuration = const Duration(milliseconds: 1000),
    this.textStyle,
  });

  @override
  Widget build(BuildContext context) {
    final effectivePercentage = percentage.clamp(0.0, 100.0);

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.0, end: effectivePercentage),
      duration: animationDuration,
      curve: Curves.easeOutCubic,
      builder: (context, animatedValue, child) {
        final displayInt = animatedValue.round();

        return SizedBox(
          width: radius * 2,
          height: radius * 2,
          child: CustomPaint(
            painter: _CircularProgressPainter(
              progress: animatedValue / 100.0,
              strokeWidth: strokeWidth,
              progressColor: progressColor,
              backgroundColor: backgroundColor,
            ),
            child: Center(
              child: Text(
                '$displayInt%',
                textAlign: TextAlign.center,
                style: textStyle ??
                    GoogleFonts.inter(
                      fontSize: (radius * 0.50).clamp(10.0, 14.0),
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFF0F172A),
                      letterSpacing: -0.5,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CircularProgressPainter extends CustomPainter {
  final double progress; // 0.0 to 1.0
  final double strokeWidth;
  final Color progressColor;
  final Color backgroundColor;

  _CircularProgressPainter({
    required this.progress,
    required this.strokeWidth,
    required this.progressColor,
    required this.backgroundColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - strokeWidth) / 2;

    // Background track ring
    final bgPaint = Paint()
      ..color = backgroundColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, bgPaint);

    if (progress > 0) {
      // Progress Arc
      final progressPaint = Paint()
        ..color = progressColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;

      const startAngle = -math.pi / 2; // 12 o'clock
      final sweepAngle = 2 * math.pi * progress;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweepAngle,
        false,
        progressPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CircularProgressPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.progressColor != progressColor ||
        oldDelegate.backgroundColor != backgroundColor;
  }
}
