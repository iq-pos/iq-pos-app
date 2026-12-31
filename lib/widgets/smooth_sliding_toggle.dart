import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';

/// Item definition for [SmoothSlidingToggle].
class SmoothToggleItem<T> {
  final T value;
  final String label;
  final IconData? icon;
  final int? count;
  final Key? key;

  const SmoothToggleItem({
    required this.value,
    required this.label,
    this.icon,
    this.count,
    this.key,
  });
}

/// A smooth sliding segmented toggle control with a sliding white pill indicator,
/// animated text styles, icon colors, and count badges.
class SmoothSlidingToggle<T> extends StatelessWidget {
  final List<SmoothToggleItem<T>> items;
  final T selectedValue;
  final ValueChanged<T> onValueChanged;
  final double height;
  final double? itemWidth;
  final EdgeInsetsGeometry padding;
  final Color backgroundColor;
  final Color indicatorColor;
  final Color activeTextColor;
  final Color inactiveTextColor;
  final Color activeIconColor;
  final Color inactiveIconColor;
  final Border? border;
  final BorderRadius borderRadius;
  final BorderRadius indicatorBorderRadius;
  final Duration duration;
  final Curve curve;
  final List<BoxShadow>? indicatorShadow;

  const SmoothSlidingToggle({
    super.key,
    required this.items,
    required this.selectedValue,
    required this.onValueChanged,
    this.height = 42,
    this.itemWidth,
    this.padding = const EdgeInsets.all(3),
    this.backgroundColor = const Color(0xFFF1F5F9),
    this.indicatorColor = Colors.white,
    this.activeTextColor = AppConstants.posTextDark,
    this.inactiveTextColor = AppConstants.posTextMedium,
    this.activeIconColor = AppConstants.posGreen,
    this.inactiveIconColor = AppConstants.posTextMedium,
    this.border,
    this.borderRadius = const BorderRadius.all(Radius.circular(12)),
    this.indicatorBorderRadius = const BorderRadius.all(Radius.circular(9)),
    this.duration = const Duration(milliseconds: 250),
    this.curve = Curves.easeInOutCubic,
    this.indicatorShadow,
  });

  @override
  Widget build(BuildContext context) {
    final selectedIndex = items.indexWhere((item) => item.value == selectedValue);
    final validIndex = selectedIndex >= 0 ? selectedIndex : 0;
    final insets = padding.resolve(Directionality.of(context));
    final borderInsets = border?.dimensions ?? EdgeInsets.zero;

    if (itemWidth != null) {
      final totalWidth = itemWidth! * items.length + insets.horizontal + borderInsets.horizontal;
      final innerHeight = (height - insets.vertical - borderInsets.vertical).clamp(0.0, double.infinity);

      return Container(
        width: totalWidth,
        height: height,
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: borderRadius,
          border: border,
        ),
        padding: padding,
        child: Stack(
          fit: StackFit.loose,
          children: [
            // Sliding background indicator
            AnimatedPositioned(
              duration: duration,
              curve: curve,
              left: validIndex * itemWidth!,
              top: 0,
              width: itemWidth!,
              height: innerHeight,
              child: Container(
                decoration: BoxDecoration(
                  color: indicatorColor,
                  borderRadius: indicatorBorderRadius,
                  boxShadow: indicatorShadow ??
                      [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.06),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                ),
              ),
            ),
            // Foreground items
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (int i = 0; i < items.length; i++)
                  _buildItem(
                    item: items[i],
                    isSelected: i == validIndex,
                    width: itemWidth!,
                    height: innerHeight,
                  ),
              ],
            ),
          ],
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        final count = items.length;
        final slotWidth = count > 0
            ? (totalWidth - insets.horizontal - borderInsets.horizontal) / count
            : 0.0;
        final innerHeight = (height - insets.vertical - borderInsets.vertical).clamp(0.0, double.infinity);

        return Container(
          width: totalWidth,
          height: height,
          decoration: BoxDecoration(
            color: backgroundColor,
            borderRadius: borderRadius,
            border: border,
          ),
          padding: padding,
          child: Stack(
            fit: StackFit.loose,
            children: [
              AnimatedPositioned(
                duration: duration,
                curve: curve,
                left: validIndex * slotWidth,
                top: 0,
                width: slotWidth,
                height: innerHeight,
                child: Container(
                  decoration: BoxDecoration(
                    color: indicatorColor,
                    borderRadius: indicatorBorderRadius,
                    boxShadow: indicatorShadow ??
                        [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.06),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ],
                  ),
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (int i = 0; i < items.length; i++)
                    Expanded(
                      child: _buildItem(
                        item: items[i],
                        isSelected: i == validIndex,
                        width: slotWidth,
                        height: innerHeight,
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildItem({
    required SmoothToggleItem<T> item,
    required bool isSelected,
    required double width,
    required double height,
  }) {
    return GestureDetector(
      key: item.key,
      onTap: () => onValueChanged(item.value),
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: width,
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (item.icon != null) ...[
              TweenAnimationBuilder<Color?>(
                duration: duration,
                curve: curve,
                tween: ColorTween(
                  begin: isSelected ? activeIconColor : inactiveIconColor,
                  end: isSelected ? activeIconColor : inactiveIconColor,
                ),
                builder: (context, color, _) => Icon(
                  item.icon,
                  size: 16,
                  color: color,
                ),
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: AnimatedDefaultTextStyle(
                duration: duration,
                curve: curve,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  color: isSelected ? activeTextColor : inactiveTextColor,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                overflow: TextOverflow.ellipsis,
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (item.count != null) ...[
              const SizedBox(width: 6),
              AnimatedContainer(
                duration: duration,
                curve: curve,
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: isSelected ? const Color(0xFFDCFCE7) : const Color(0xFFE2E8F0),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${item.count}',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isSelected ? const Color(0xFF15803D) : const Color(0xFF64748B),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
