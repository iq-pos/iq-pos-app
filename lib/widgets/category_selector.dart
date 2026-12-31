import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/category_model.dart';
import '../state/product_catalog.dart' show kAllCategories;

// The sentinel lives with the shared product state, which is what filters on
// it. Re-exported so every screen that already imports this file for the two
// widgets keeps getting the constant with them.
export '../state/product_catalog.dart' show kAllCategories;

// ══════════════════════════════════════════════════════
//  CATEGORY SELECTION
//  Two presentations over one selection model, shared by
//  Dine-In and Quick Sale:
//    • CategoryDropdownButton — icon that opens a popup list
//    • CategoryCardsRow       — scrollable cards with arrows
//  Both speak in category names, with 'All' meaning no filter.
// ══════════════════════════════════════════════════════

/// Ordered option list: 'All' followed by every category name.
List<String> categoryOptions(List<CategoryModel> categories) {
  return [kAllCategories, ...categories.map((c) => c.name)];
}

/// Icon button that opens a popup of every category.
///
/// Replaces the old always-on category rail: the list is one tap away and
/// costs no horizontal space when closed.
class CategoryDropdownButton extends StatelessWidget {
  final List<CategoryModel> categories;
  final String selected;
  final ValueChanged<String> onSelected;

  /// Product count per category name, shown as a trailing badge when supplied.
  final Map<String, int>? productCounts;

  const CategoryDropdownButton({
    super.key,
    required this.categories,
    required this.selected,
    required this.onSelected,
    this.productCounts,
  });

  @override
  Widget build(BuildContext context) {
    final options = categoryOptions(categories);
    final isFiltered = selected != kAllCategories;

    return PopupMenuButton<String>(
      tooltip: 'Filter by category',
      offset: const Offset(0, 52),
      color: Colors.white,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.16),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 250, maxWidth: 300, maxHeight: 420),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppConstants.posBorderMedium),
      ),
      onSelected: onSelected,
      itemBuilder: (context) => [
        for (final name in options)
          PopupMenuItem<String>(
            value: name,
            padding: EdgeInsets.zero,
            height: 44,
            child: _MenuRow(
              name: name,
              isActive: name == selected,
              count: productCounts?[name],
            ),
          ),
      ],
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: isFiltered ? AppConstants.posGreen : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isFiltered ? AppConstants.posGreen : AppConstants.posBorderMedium,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.04),
              blurRadius: 5,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Icon(
          Icons.menu_rounded,
          size: 21,
          color: isFiltered ? Colors.white : AppConstants.posTextDark,
        ),
      ),
    );
  }
}

class _MenuRow extends StatelessWidget {
  final String name;
  final bool isActive;
  final int? count;

  const _MenuRow({required this.name, required this.isActive, this.count});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: isActive ? AppConstants.posGreenLight : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isActive ? AppConstants.posGreenBorder : Colors.transparent),
      ),
      child: Row(
        children: [
          Icon(
            name == kAllCategories ? Icons.apps_rounded : Icons.local_offer_outlined,
            size: 17,
            color: isActive ? AppConstants.posGreenDark : AppConstants.posTextMedium,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                color: isActive ? AppConstants.posGreenDark : AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          if (count != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: isActive ? Colors.white : const Color(0xFFF3F4F6),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '$count',
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          if (isActive) ...[
            const SizedBox(width: 6),
            const Icon(Icons.check_rounded, size: 16, color: AppConstants.posGreen),
          ],
        ],
      ),
    );
  }
}

/// Horizontally scrollable row of category cards, flanked by scroll arrows.
class CategoryCardsRow extends StatefulWidget {
  final List<CategoryModel> categories;
  final String selected;
  final ValueChanged<String> onSelected;
  final Map<String, int>? productCounts;

  const CategoryCardsRow({
    super.key,
    required this.categories,
    required this.selected,
    required this.onSelected,
    this.productCounts,
  });

  /// Height of the whole card, including its padding. The option labels pin
  /// their line height explicitly, so this stays predictable across fonts.
  static const double height = 76;

  @override
  State<CategoryCardsRow> createState() => _CategoryCardsRowState();
}

class _CategoryCardsRowState extends State<CategoryCardsRow> {
  final ScrollController _controller = ScrollController();

  /// Roughly one and a half cards per arrow press.
  static const double _scrollStep = 260;

  bool _canScrollBack = false;
  bool _canScrollForward = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_syncArrows);
    // Extent is only known after the first layout pass.
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrows());
  }

  @override
  void didUpdateWidget(CategoryCardsRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.categories.length != widget.categories.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncArrows());
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_syncArrows);
    _controller.dispose();
    super.dispose();
  }

  void _syncArrows() {
    if (!mounted || !_controller.hasClients) return;

    final position = _controller.position;
    final back = position.pixels > 2;
    final forward = position.pixels < position.maxScrollExtent - 2;

    if (back != _canScrollBack || forward != _canScrollForward) {
      setState(() {
        _canScrollBack = back;
        _canScrollForward = forward;
      });
    }
  }

  void _scrollBy(double delta) {
    if (!_controller.hasClients) return;
    final target = (_controller.offset + delta).clamp(
      0.0,
      _controller.position.maxScrollExtent,
    );
    _controller.animateTo(
      target,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final options = categoryOptions(widget.categories);

    // One white card holds the arrows and every option, so the section reads
    // as a single surface rather than a row of loose tiles.
    return Container(
      height: CategoryCardsRow.height,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posBorderMedium),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          _arrow(
            icon: Icons.chevron_left_rounded,
            enabled: _canScrollBack,
            onTap: () => _scrollBy(-_scrollStep),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ListView.separated(
              controller: _controller,
              scrollDirection: Axis.horizontal,
              itemCount: options.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, i) => _categoryCard(options[i]),
            ),
          ),
          const SizedBox(width: 8),
          _arrow(
            icon: Icons.chevron_right_rounded,
            enabled: _canScrollForward,
            onTap: () => _scrollBy(_scrollStep),
          ),
        ],
      ),
    );
  }

  Widget _arrow({
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: enabled ? Colors.white : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppConstants.posBorderMedium),
          ),
          child: Icon(
            icon,
            size: 20,
            color: enabled ? AppConstants.posTextDark : AppConstants.posTextLight,
          ),
        ),
      ),
    );
  }

  Widget _categoryCard(String name) {
    final isSelected = widget.selected == name;
    final count = widget.productCounts?[name];
    final isAll = name == kAllCategories;

    return GestureDetector(
      onTap: () => widget.onSelected(name),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        width: 148,
        // Tight vertical padding: the options sit on the section card, so they
        // are tinted rather than raised — no white tiles on a white surface.
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? AppConstants.posGreenLight : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? AppConstants.posGreen : AppConstants.posBorderMedium,
            width: isSelected ? 1.5 : 1.0,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: AppConstants.posGreen.withValues(alpha: 0.14),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: isSelected ? Colors.white : AppConstants.posGreenLight,
                borderRadius: BorderRadius.circular(10),
                border: isSelected
                    ? Border.all(color: AppConstants.posGreenBorder, width: 1.0)
                    : null,
              ),
              child: Icon(
                isAll ? Icons.apps_rounded : Icons.local_offer_rounded,
                size: 18,
                color: AppConstants.posGreenDark,
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      height: 1.25,
                      fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  if (count != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      '$count ${count == 1 ? 'item' : 'items'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        height: 1.25,
                        fontWeight: FontWeight.w500,
                        color: isSelected
                            ? AppConstants.posGreenDark
                            : AppConstants.posTextLight,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
