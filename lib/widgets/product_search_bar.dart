import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/category_model.dart';
import 'category_selector.dart';

/// Category filter + product search, as one row.
///
/// Shared by Quick Sale and Dine-In so both screens open with an identical
/// menu section. The field lifts on focus — green border, tinted ring — so the
/// active input is obvious on a busy POS screen.
class ProductSearchBar extends StatefulWidget {
  final List<CategoryModel> categories;
  final String selectedCategory;
  final ValueChanged<String> onCategorySelected;

  /// Product count per category name, shown as badges in the dropdown.
  final Map<String, int>? productCounts;

  final TextEditingController controller;
  final ValueChanged<String> onQueryChanged;

  /// Current query, used to decide whether the clear button shows.
  final String query;

  final String hintText;

  const ProductSearchBar({
    super.key,
    required this.categories,
    required this.selectedCategory,
    required this.onCategorySelected,
    required this.controller,
    required this.onQueryChanged,
    required this.query,
    this.productCounts,
    this.hintText = 'Search product by name or SKU...',
  });

  @override
  State<ProductSearchBar> createState() => _ProductSearchBarState();
}

class _ProductSearchBarState extends State<ProductSearchBar> {
  final FocusNode _focusNode = FocusNode();
  bool _isFocused = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_syncFocus);
  }

  @override
  void dispose() {
    _focusNode.removeListener(_syncFocus);
    _focusNode.dispose();
    super.dispose();
  }

  void _syncFocus() {
    if (_focusNode.hasFocus != _isFocused) {
      setState(() => _isFocused = _focusNode.hasFocus);
    }
  }

  void _clear() {
    widget.controller.clear();
    widget.onQueryChanged('');
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Row(
        children: [
          CategoryDropdownButton(
            categories: widget.categories,
            selected: widget.selectedCategory,
            productCounts: widget.productCounts,
            onSelected: widget.onCategorySelected,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              height: 46,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _isFocused ? AppConstants.posGreen : AppConstants.posBorderMedium,
                  width: _isFocused ? 1.5 : 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: _isFocused
                        ? AppConstants.posGreen.withValues(alpha: 0.16)
                        : Colors.black.withValues(alpha: 0.04),
                    blurRadius: _isFocused ? 10 : 5,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                children: [
                  const SizedBox(width: 14),
                  Icon(
                    Icons.search_rounded,
                    size: 20,
                    color: _isFocused ? AppConstants.posGreen : const Color(0xFF9CA3AF),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: widget.controller,
                      focusNode: _focusNode,
                      onChanged: widget.onQueryChanged,
                      textAlignVertical: TextAlignVertical.center,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        height: 1.25,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      cursorColor: AppConstants.posGreen,
                      decoration: InputDecoration(
                        isCollapsed: true,
                        hintText: widget.hintText,
                        hintStyle: GoogleFonts.inter(
                          fontSize: 14,
                          height: 1.25,
                          color: AppConstants.posTextLight,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        border: InputBorder.none,
                        // The app-wide InputDecorationTheme is filled with the
                        // dark-theme `inputFill`; left inherited it paints a
                        // black box inside this white pill. The pill itself is
                        // the surface, so the field draws nothing of its own.
                        filled: false,
                        fillColor: Colors.transparent,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                      ),
                    ),
                  ),
                  if (widget.query.isNotEmpty)
                    IconButton(
                      onPressed: _clear,
                      icon: const Icon(Icons.close_rounded, size: 18),
                      color: AppConstants.posTextMedium,
                      splashRadius: 18,
                      tooltip: 'Clear search',
                    )
                  else
                    const SizedBox(width: 14),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
