import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/category_model.dart';
import '../services/category_service.dart';
import '../state/product_catalog.dart';
import '../utils/api_error_helper.dart';
import '../widgets/api_error_dialog.dart';
import '../widgets/category_dialog.dart';

class CategoryScreen extends StatefulWidget {
  const CategoryScreen({super.key});

  @override
  State<CategoryScreen> createState() => _CategoryScreenState();
}

class _CategoryScreenState extends State<CategoryScreen> {
  bool _isLoading = true;
  List<CategoryModel> _categories = [];
  int _currentPage = 1;
  int _totalPages = 1;
  int _totalCount = 0;
  final int _limit = 40;
  String _searchQuery = '';
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    ProductCatalog.instance.addListener(_onCatalogChanged);
    _loadCategoriesFromCatalog();
    unawaited(ProductCatalog.instance.ensureLoaded());
  }

  @override
  void dispose() {
    ProductCatalog.instance.removeListener(_onCatalogChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _onCatalogChanged() {
    if (!mounted) return;
    _loadCategoriesFromCatalog();
  }

  void _loadCategoriesFromCatalog({int? page}) {
    if (page != null) _currentPage = page;
    final allCats = ProductCatalog.instance.categories;
    final query = _searchQuery.trim().toLowerCase();
    final filtered = query.isEmpty
        ? allCats
        : allCats.where((c) {
            final name = c.name.toLowerCase();
            final desc = (c.description ?? '').toLowerCase();
            return name.contains(query) || desc.contains(query);
          }).toList();

    _totalCount = filtered.length;
    _totalPages = (filtered.isEmpty ? 1 : ((filtered.length - 1) ~/ _limit) + 1);
    if (_currentPage > _totalPages) _currentPage = _totalPages;
    if (_currentPage < 1) _currentPage = 1;

    final start = (_currentPage - 1) * _limit;
    _categories = filtered.skip(start).take(_limit).toList();
    _isLoading = ProductCatalog.instance.isInitialLoading;
    setState(() {});
  }

  void _showSnackBar(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: GoogleFonts.inter(color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
        backgroundColor: isError ? AppConstants.posRed : AppConstants.posGreen,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(16),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  // ── POPUP DIALOG for Add & Edit Category ──
  void _openCategoryDialog({CategoryModel? category}) {
    showCategoryDialog(
      context: context,
      category: category,
      onCategorySaved: () => _loadCategoriesFromCatalog(),
      showSnackBar: _showSnackBar,
    );
  }

  // ── DELETE CONFIRMATION DIALOG ──
  void _confirmDeleteCategory(CategoryModel category) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete Category',
          style: GoogleFonts.inter(fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        content: Text(
          'Are you sure you want to delete category "${category.name}"? This action cannot be undone.',
          style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              setState(() => _isLoading = true);

              late final Map<String, dynamic> res;
              try {
                res = await CategoryService.instance.deleteCategory(category.id);
              } catch (e) {
                res = ApiErrorHelper.fromException(e);
              }
              if (!mounted) return;
              if (res['success'] == true) {
                // Remove locally from SQLite & in-memory state and trigger refresh
                ProductCatalog.instance.removeCategory(category.id);
                unawaited(ProductCatalog.instance.refresh());
                _showSnackBar(
                  ApiErrorHelper.sanitizeSuccessMessage(
                    res['message'],
                    'Category deleted successfully',
                  ),
                );
              } else {
                setState(() => _isLoading = false);
                await showApiErrorPopupFromResult(context, res);
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posRed,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            child: Text('Delete', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppConstants.posBackground,
      child: Column(
        children: [
          _buildHeader(),
          Expanded(
            child: _isLoading
                ? const Center(
                    child: CircularProgressIndicator(color: AppConstants.posGreen),
                  )
                : SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildTableCard(),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  // ── HEADER ──
  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0))),
      ),
      child: Row(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Category Management',
                style: GoogleFonts.inter(
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 4),
              Text(
                'Organize menu categories and display statuses.',
                style: GoogleFonts.inter(
                  fontSize: 14,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
          const Spacer(),
          // Add Category Button (Triggers Popup Modal)
          ElevatedButton.icon(
            onPressed: () => _openCategoryDialog(),
            icon: const Icon(Icons.add_rounded, size: 20, color: Colors.white),
            label: Text(
              'Add Category',
              style: GoogleFonts.inter(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              elevation: 0,
            ),
          ),
        ],
      ),
    );
  }

  // ── TABLE CARD ──
  Widget _buildTableCard() {
    final startItem = _totalCount == 0 ? 0 : ((_currentPage - 1) * _limit) + 1;
    final endItem = (_currentPage * _limit) > _totalCount ? _totalCount : (_currentPage * _limit);

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          // Filter Bar
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                SizedBox(
                  width: 300,
                  height: 42,
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (v) {
                      _searchQuery = v;
                      _loadCategoriesFromCatalog(page: 1);
                    },
                    style: GoogleFonts.inter(fontSize: 14, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    decoration: InputDecoration(
                      hintText: 'Search categories...',
                      hintStyle: GoogleFonts.inter(fontSize: 14, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      prefixIcon: const Icon(Icons.search_rounded, size: 20, color: Color(0xFF9CA3AF)),
                      filled: true,
                      fillColor: const Color(0xFFF9FAFB),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
                      ),
                      contentPadding: const EdgeInsets.symmetric(vertical: 10),
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  'Showing 40 categories per page',
                  style: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFF0F0F0)),

          // Table Header
          Container(
            color: const Color(0xFFF9FAFB),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Row(
              children: [
                Expanded(flex: 3, child: _tableHeader('CATEGORY NAME')),
                Expanded(flex: 4, child: _tableHeader('DESCRIPTION')),
                Expanded(flex: 2, child: _tableHeader('STATUS')),
                Expanded(flex: 2, child: _tableHeader('ACTIONS', textAlign: TextAlign.right)),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFF0F0F0)),

          // Table Body
          _categories.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(40),
                  child: Center(
                    child: Column(
                      children: [
                        const Icon(Icons.category_outlined, size: 48, color: Color(0xFF9CA3AF)),
                        const SizedBox(height: 12),
                        Text(
                          'No categories found',
                          style: GoogleFonts.inter(fontSize: 15, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: _categories.length,
                  separatorBuilder: (context, index) => const Divider(height: 1, color: Color(0xFFF3F4F6)),
                  itemBuilder: (_, i) {
                    final cat = _categories[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                      child: Row(
                        children: [
                          // Category Name
                          Expanded(
                            flex: 3,
                            child: Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    color: AppConstants.posGreenLight,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Center(
                                    child: Text(
                                      cat.name.substring(0, 1).toUpperCase(),
                                      style: GoogleFonts.inter(
                                        fontWeight: FontWeight.w700,
                                        color: AppConstants.posGreen,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  cat.name,
                                  style: GoogleFonts.inter(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 14,
                                    color: AppConstants.posTextDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ],
                            ),
                          ),
                          // Description
                          Expanded(
                            flex: 4,
                            child: Text(
                              cat.description ?? '—',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          // Status Badge
                          Expanded(
                            flex: 2,
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: cat.isActive
                                      ? AppConstants.posGreenLight
                                      : const Color(0xFFF3F4F6),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      width: 6,
                                      height: 6,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: cat.isActive
                                            ? AppConstants.posGreen
                                            : AppConstants.posTextMedium,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      cat.status,
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: cat.isActive
                                            ? AppConstants.posGreen
                                            : AppConstants.posTextMedium,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          // Actions
                          Expanded(
                            flex: 2,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 18, color: Color(0xFF6B7280)),
                                  onPressed: () => _openCategoryDialog(category: cat),
                                  tooltip: 'Edit Category',
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded, size: 18, color: AppConstants.posRed),
                                  onPressed: () => _confirmDeleteCategory(cat),
                                  tooltip: 'Delete Category',
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),

          // Pagination Footer
          const Divider(height: 1, color: Color(0xFFF0F0F0)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Text(
                  'Showing $startItem-$endItem of $_totalCount categories',
                  style: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const Spacer(),
                _buildPaginationControls(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _tableHeader(String label, {TextAlign textAlign = TextAlign.left}) {
    return Text(
      label,
      textAlign: textAlign,
      style: GoogleFonts.inter(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: AppConstants.posTextMedium,
        letterSpacing: 0.5,
      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
    );
  }

  Widget _buildPaginationControls() {
    return Row(
      children: [
        IconButton(
          onPressed: _currentPage > 1 ? () => _loadCategoriesFromCatalog(page: _currentPage - 1) : null,
          icon: const Icon(Icons.chevron_left_rounded),
          iconSize: 20,
        ),
        for (int p = 1; p <= _totalPages; p++) ...[
          if (p == 1 || p == _totalPages || (p >= _currentPage - 1 && p <= _currentPage + 1))
            GestureDetector(
              onTap: () => _loadCategoriesFromCatalog(page: p),
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 3),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: p == _currentPage ? AppConstants.posGreen : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: p == _currentPage ? AppConstants.posGreen : const Color(0xFFE5E7EB),
                  ),
                ),
                child: Text(
                  '$p',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: p == _currentPage ? FontWeight.w700 : FontWeight.w500,
                    color: p == _currentPage ? Colors.white : AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ),
        ],
        IconButton(
          onPressed:
              _currentPage < _totalPages ? () => _loadCategoriesFromCatalog(page: _currentPage + 1) : null,
          icon: const Icon(Icons.chevron_right_rounded),
          iconSize: 20,
        ),
      ],
    );
  }
}
