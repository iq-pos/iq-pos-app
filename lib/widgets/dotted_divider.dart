import 'package:flutter/material.dart';

/// A clean dotted divider for POS carts, dialogs, and receipt cards.
class DottedDivider extends StatelessWidget {
  final double height;
  final Color color;
  final double dotRadius;
  final double spacing;

  const DottedDivider({
    super.key,
    this.height = 1.0,
    this.color = const Color(0xFFD1D5DB),
    this.dotRadius = 1.5,
    this.spacing = 3.5,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final boxWidth = constraints.constrainWidth();
        final diameter = dotRadius * 2;
        final step = diameter + spacing;
        final count = (boxWidth / step).floor();
        if (count <= 0) return const SizedBox.shrink();

        return SizedBox(
          width: boxWidth,
          height: diameter,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(count, (_) {
              return Container(
                width: diameter,
                height: diameter,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                ),
              );
            }),
          ),
        );
      },
    );
  }
}
