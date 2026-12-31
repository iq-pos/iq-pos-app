import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/modifier_model.dart';
import '../models/product_model.dart';
import 'app_dropdown.dart';

enum InventorySectionTab {
  products,
  modifierSets,
  modifiers,
}

/// Smoothly animated 3-option segmented control for Products / Modifier Set / Modifiers.
class InventoryTabToggle extends StatelessWidget {
  final InventorySectionTab activeTab;
  final int productsCount;
  final int modifierSetsCount;
  final int modifiersCount;
  final ValueChanged<InventorySectionTab> onChanged;

  const InventoryTabToggle({
    super.key,
    required this.activeTab,
    required this.productsCount,
    required this.modifierSetsCount,
    required this.modifiersCount,
    required this.onChanged,
  });

  double get _alignmentX {
    switch (activeTab) {
      case InventorySectionTab.products:
        return -1.0;
      case InventorySectionTab.modifierSets:
        return 0.0;
      case InventorySectionTab.modifiers:
        return 1.0;
    }
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Container(
        width: 396,
        height: 42,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: const Color(0xFFF3F4F6),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE5E7EB)),
        ),
        child: Stack(
          children: [
            AnimatedAlign(
              alignment: Alignment(_alignmentX, 0),
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeInOutCubic,
              child: FractionallySizedBox(
                widthFactor: 1 / 3,
                heightFactor: 1,
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(9),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x14000000),
                        blurRadius: 6,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Row(
              children: [
                _tabSegment(
                  label: 'Products',
                  count: productsCount,
                  selected: activeTab == InventorySectionTab.products,
                  accentColor: AppConstants.posGreenDark,
                  onTap: () => onChanged(InventorySectionTab.products),
                ),
                _tabSegment(
                  label: 'Modifier Set',
                  count: modifierSetsCount,
                  selected: activeTab == InventorySectionTab.modifierSets,
                  accentColor: const Color(0xFF7C3AED),
                  onTap: () => onChanged(InventorySectionTab.modifierSets),
                ),
                _tabSegment(
                  label: 'Modifiers',
                  count: modifiersCount,
                  selected: activeTab == InventorySectionTab.modifiers,
                  accentColor: const Color(0xFF2563EB),
                  onTap: () => onChanged(InventorySectionTab.modifiers),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _tabSegment({
    required String label,
    required int count,
    required bool selected,
    required Color accentColor,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Center(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: AnimatedDefaultTextStyle(
                  duration: const Duration(milliseconds: 180),
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                    color: selected ? accentColor : AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: selected
                      ? accentColor.withValues(alpha: 0.12)
                      : const Color(0xFFE5E7EB),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '$count',
                  style: GoogleFonts.inter(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? accentColor : AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Right-side Drawer Form for Adding / Editing an individual Modifier.
class ModifierDrawerForm extends StatelessWidget {
  final GlobalKey<FormState> formKey;
  final bool isEditing;
  final bool isSaving;
  final TextEditingController nameCtrl;
  final TextEditingController priceCtrl;
  final String status;
  final TextEditingController? activeInputCtrl;
  final bool isKeyboardOpen;
  final void Function(TextEditingController ctrl, String label, {bool isNumeric})
      onActivateKeyboard;
  final ValueChanged<String> onStatusChanged;
  final VoidCallback onClose;
  final VoidCallback onSave;

  const ModifierDrawerForm({
    super.key,
    required this.formKey,
    required this.isEditing,
    required this.isSaving,
    required this.nameCtrl,
    required this.priceCtrl,
    required this.status,
    required this.activeInputCtrl,
    required this.isKeyboardOpen,
    required this.onActivateKeyboard,
    required this.onStatusChanged,
    required this.onClose,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF2563EB);
    return Column(
      children: [
        _buildDrawerHeader(
          icon: isEditing ? Icons.edit_rounded : Icons.tune_rounded,
          title: isEditing ? 'Edit Modifier' : 'Add Modifier',
          badgeLabel: 'MODIFIER',
          accent: accent,
          onClose: onClose,
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Form(
              key: formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFBFDBFE)),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.info_outline_rounded,
                          size: 18,
                          color: accent,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Create reusable modifiers here and link them across one or more Modifier Sets.',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: const Color(0xFF1E40AF),
                              height: 1.35,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  _fieldLabel('Modifier Name *'),
                  TextFormField(
                    key: const ValueKey('modifier_name_field'),
                    controller: nameCtrl,
                    keyboardType: TextInputType.none,
                    showCursor: true,
                    onTap: () => onActivateKeyboard(
                      nameCtrl,
                      'Modifier Name',
                      isNumeric: false,
                    ),
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    decoration: _fieldDeco(
                      'e.g. Extra Cheese',
                      isActive: activeInputCtrl == nameCtrl && isKeyboardOpen,
                    ),
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) {
                        return 'Modifier name is required';
                      }
                      if (v.trim().length > 150) {
                        return 'Modifier name cannot exceed 150 characters';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 18),
                  _fieldLabel('Modifier Price (₹) *'),
                  TextFormField(
                    key: const ValueKey('modifier_price_field'),
                    controller: priceCtrl,
                    keyboardType: TextInputType.none,
                    showCursor: true,
                    onTap: () => onActivateKeyboard(
                      priceCtrl,
                      'Modifier Price',
                      isNumeric: true,
                    ),
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    decoration: _fieldDeco(
                      '0.00',
                      isActive: activeInputCtrl == priceCtrl && isKeyboardOpen,
                    ),
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) {
                        return 'Modifier price is required';
                      }
                      final parsed = double.tryParse(v.trim());
                      if (parsed == null || parsed < 0) {
                        return 'Enter a valid non-negative price';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 18),
                  _fieldLabel('Status'),
                  AppDropdown<String>(
                    value: status,
                    hint: 'Select status',
                    icon: Icons.toggle_on_rounded,
                    items: const [
                      AppDropdownItem(value: 'Active', label: 'Active'),
                      AppDropdownItem(value: 'Inactive', label: 'Inactive'),
                    ],
                    onChanged: onStatusChanged,
                  ),
                ],
              ),
            ),
          ),
        ),
        _buildDrawerFooter(
          accent: accent,
          saveLabel: isEditing ? 'Update Modifier' : 'Save Modifier',
          isSaving: isSaving,
          onCancel: onClose,
          onSave: onSave,
        ),
      ],
    );
  }
}

/// Right-side Drawer Form for Adding / Editing a Modifier Set.
class ModifierSetDrawerForm extends StatelessWidget {
  final GlobalKey<FormState> formKey;
  final bool isEditing;
  final bool isSaving;
  final TextEditingController nameCtrl;
  final TextEditingController minCtrl;
  final TextEditingController maxCtrl;
  final TextEditingController productSearchCtrl;
  final TextEditingController modifierSearchCtrl;
  final String status;
  final List<ProductModel> allProducts;
  final List<ModifierModel> allModifiers;
  final Set<int> selectedProductIds;
  final Set<int> selectedModifierIds;
  final TextEditingController? activeInputCtrl;
  final bool isKeyboardOpen;
  final void Function(TextEditingController ctrl, String label, {bool isNumeric})
      onActivateKeyboard;
  final ValueChanged<String> onStatusChanged;
  final ValueChanged<int> onToggleProduct;
  final VoidCallback onSelectAllNormalProducts;
  final VoidCallback onClearProducts;
  final ValueChanged<int> onToggleModifier;
  final VoidCallback onClearModifiers;
  final VoidCallback onSearchQueryChanged;
  final VoidCallback onClose;
  final VoidCallback onSave;

  const ModifierSetDrawerForm({
    super.key,
    required this.formKey,
    required this.isEditing,
    required this.isSaving,
    required this.nameCtrl,
    required this.minCtrl,
    required this.maxCtrl,
    required this.productSearchCtrl,
    required this.modifierSearchCtrl,
    required this.status,
    required this.allProducts,
    required this.allModifiers,
    required this.selectedProductIds,
    required this.selectedModifierIds,
    required this.activeInputCtrl,
    required this.isKeyboardOpen,
    required this.onActivateKeyboard,
    required this.onStatusChanged,
    required this.onToggleProduct,
    required this.onSelectAllNormalProducts,
    required this.onClearProducts,
    required this.onToggleModifier,
    required this.onClearModifiers,
    required this.onSearchQueryChanged,
    required this.onClose,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF7C3AED);
    final prodQuery = productSearchCtrl.text.trim().toLowerCase();
    final selectableProducts = allProducts.where((p) {
      final isSelectableType = p.isNormal || selectedProductIds.contains(p.id);
      if (!isSelectableType) return false;
      if (prodQuery.isEmpty) return true;
      return p.name.toLowerCase().contains(prodQuery) ||
          (p.sku ?? '').toLowerCase().contains(prodQuery) ||
          (p.categoryName ?? '').toLowerCase().contains(prodQuery);
    }).toList();

    final modQuery = modifierSearchCtrl.text.trim().toLowerCase();
    final selectableModifiers = allModifiers.where((m) {
      if (modQuery.isEmpty) return true;
      return m.name.toLowerCase().contains(modQuery);
    }).toList();

    return Column(
      children: [
        _buildDrawerHeader(
          icon: isEditing ? Icons.edit_rounded : Icons.layers_rounded,
          title: isEditing ? 'Edit Modifier Set' : 'Add Modifier Set',
          badgeLabel: 'MODIFIER SET',
          accent: accent,
          onClose: onClose,
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Form(
              key: formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _fieldLabel('Modifier Set Name *'),
                  TextFormField(
                    key: const ValueKey('modifier_set_name_field'),
                    controller: nameCtrl,
                    keyboardType: TextInputType.none,
                    showCursor: true,
                    onTap: () => onActivateKeyboard(
                      nameCtrl,
                      'Modifier Set Name',
                      isNumeric: false,
                    ),
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    decoration: _fieldDeco(
                      'e.g. Burger Add-ons',
                      isActive: activeInputCtrl == nameCtrl && isKeyboardOpen,
                    ),
                    validator: (v) {
                      if (v == null || v.trim().isEmpty) {
                        return 'Modifier Set name is required';
                      }
                      if (v.trim().length > 150) {
                        return 'Modifier Set name cannot exceed 150 characters';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 18),

                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _fieldLabel('Minimum Selection *'),
                            TextFormField(
                              key: const ValueKey('modifier_set_min_field'),
                              controller: minCtrl,
                              keyboardType: TextInputType.none,
                              showCursor: true,
                              onTap: () => onActivateKeyboard(
                                minCtrl,
                                'Minimum Selection',
                                isNumeric: true,
                              ),
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              decoration: _fieldDeco(
                                '0',
                                isActive:
                                    activeInputCtrl == minCtrl && isKeyboardOpen,
                              ),
                              validator: (v) {
                                final minVal = int.tryParse((v ?? '').trim());
                                if (minVal == null || minVal < 0) {
                                  return 'Must be integer >= 0';
                                }
                                final maxVal =
                                    int.tryParse(maxCtrl.text.trim());
                                if (maxVal != null && minVal > maxVal) {
                                  return 'Cannot exceed Max';
                                }
                                return null;
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _fieldLabel('Maximum Selection *'),
                            TextFormField(
                              key: const ValueKey('modifier_set_max_field'),
                              controller: maxCtrl,
                              keyboardType: TextInputType.none,
                              showCursor: true,
                              onTap: () => onActivateKeyboard(
                                maxCtrl,
                                'Maximum Selection',
                                isNumeric: true,
                              ),
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              decoration: _fieldDeco(
                                '1',
                                isActive:
                                    activeInputCtrl == maxCtrl && isKeyboardOpen,
                              ),
                              validator: (v) {
                                final maxVal = int.tryParse((v ?? '').trim());
                                if (maxVal == null || maxVal < 1) {
                                  return 'Must be integer >= 1';
                                }
                                final minVal =
                                    int.tryParse(minCtrl.text.trim());
                                if (minVal != null && maxVal < minVal) {
                                  return 'Must be >= Min';
                                }
                                return null;
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '0 minimum makes the set optional. Same modifier can be selected multiple times up to Maximum Selection.',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      color: AppConstants.posTextMedium,
                      height: 1.35,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 18),

                  _fieldLabel('Status'),
                  AppDropdown<String>(
                    value: status,
                    hint: 'Select status',
                    icon: Icons.toggle_on_rounded,
                    items: const [
                      AppDropdownItem(value: 'Active', label: 'Active'),
                      AppDropdownItem(value: 'Inactive', label: 'Inactive'),
                    ],
                    onChanged: onStatusChanged,
                  ),
                  const SizedBox(height: 22),
                  const Divider(height: 1, color: Color(0xFFE5E7EB)),
                  const SizedBox(height: 18),

                  // ── Products Multi-Select Picker ──
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Normal Products (${selectedProductIds.length} selected)',
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      TextButton(
                        onPressed: onSelectAllNormalProducts,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          'Select All',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posGreenDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      if (selectedProductIds.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        TextButton(
                          onPressed: onClearProducts,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            'Clear',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posRed,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: productSearchCtrl,
                    keyboardType: TextInputType.none,
                    showCursor: true,
                    onTap: () => onActivateKeyboard(
                      productSearchCtrl,
                      'Search Products',
                      isNumeric: false,
                    ),
                    onChanged: (_) => onSearchQueryChanged(),
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    decoration: _searchDeco(
                      hint: 'Search normal products...',
                      ctrl: productSearchCtrl,
                      isActive:
                          activeInputCtrl == productSearchCtrl && isKeyboardOpen,
                      onClear: () {
                        productSearchCtrl.clear();
                        onSearchQueryChanged();
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 190),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                    ),
                    child: selectableProducts.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(16),
                            child: Center(
                              child: Text(
                                allProducts.where((p) => p.isNormal).isEmpty
                                    ? 'No normal products available yet.'
                                    : 'No normal products match your search.',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  color: AppConstants.posTextMedium,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          )
                        : ListView.separated(
                            shrinkWrap: true,
                            itemCount: selectableProducts.length,
                            separatorBuilder: (_, _) => const Divider(
                              height: 1,
                              color: Color(0xFFF3F4F6),
                            ),
                            itemBuilder: (context, idx) {
                              final p = selectableProducts[idx];
                              final checked = selectedProductIds.contains(p.id);
                              return InkWell(
                                onTap: () => onToggleProduct(p.id),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        checked
                                            ? Icons.check_box_rounded
                                            : Icons.check_box_outline_blank_rounded,
                                        size: 20,
                                        color: checked
                                            ? accent
                                            : const Color(0xFF9CA3AF),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              p.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: GoogleFonts.inter(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: AppConstants.posTextDark,
                                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                            ),
                                            Text(
                                              '${p.categoryName ?? "General"} · ₹${p.price.toStringAsFixed(2)}',
                                              style: GoogleFonts.inter(
                                                fontSize: 11,
                                                color:
                                                    AppConstants.posTextMedium,
                                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),

                  const SizedBox(height: 22),

                  // ── Modifiers Multi-Select Picker ──
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Modifiers * (${selectedModifierIds.length} selected)',
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      if (selectedModifierIds.isNotEmpty)
                        TextButton(
                          onPressed: onClearModifiers,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: Text(
                            'Clear',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posRed,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: modifierSearchCtrl,
                    keyboardType: TextInputType.none,
                    showCursor: true,
                    onTap: () => onActivateKeyboard(
                      modifierSearchCtrl,
                      'Search Modifiers',
                      isNumeric: false,
                    ),
                    onChanged: (_) => onSearchQueryChanged(),
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    decoration: _searchDeco(
                      hint: 'Search existing modifiers...',
                      ctrl: modifierSearchCtrl,
                      isActive:
                          activeInputCtrl == modifierSearchCtrl && isKeyboardOpen,
                      onClear: () {
                        modifierSearchCtrl.clear();
                        onSearchQueryChanged();
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 200),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                    ),
                    child: selectableModifiers.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(16),
                            child: Center(
                              child: Text(
                                allModifiers.isEmpty
                                    ? 'No modifiers created yet. Use "Add Modifier" first.'
                                    : 'No modifiers match your search.',
                                textAlign: TextAlign.center,
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  color: AppConstants.posTextMedium,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          )
                        : ListView.separated(
                            shrinkWrap: true,
                            itemCount: selectableModifiers.length,
                            separatorBuilder: (_, _) => const Divider(
                              height: 1,
                              color: Color(0xFFF3F4F6),
                            ),
                            itemBuilder: (context, idx) {
                              final m = selectableModifiers[idx];
                              final checked =
                                  selectedModifierIds.contains(m.id);
                              return InkWell(
                                onTap: () => onToggleModifier(m.id),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        checked
                                            ? Icons.check_box_rounded
                                            : Icons.check_box_outline_blank_rounded,
                                        size: 20,
                                        color: checked
                                            ? accent
                                            : const Color(0xFF9CA3AF),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          m.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: AppConstants.posTextDark,
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                      ),
                                      if (!m.isActive) ...[
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF3F4F6),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            'Inactive',
                                            style: GoogleFonts.inter(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: const Color(0xFF6B7280),
                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                      ],
                                      Text(
                                        m.price > 0
                                            ? '+₹${m.price.toStringAsFixed(2)}'
                                            : 'Free',
                                        style: GoogleFonts.inter(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          color: m.price > 0
                                              ? AppConstants.posGreenDark
                                              : AppConstants.posTextMedium,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
        _buildDrawerFooter(
          accent: accent,
          saveLabel: isEditing ? 'Update Modifier Set' : 'Save Modifier Set',
          isSaving: isSaving,
          onCancel: onClose,
          onSave: onSave,
        ),
      ],
    );
  }
}

/// Data table rendering centralized Modifiers inside InventoryScreen.
class ModifiersDataTable extends StatelessWidget {
  final List<ModifierModel> modifiers;
  final Map<int, int> setCountByModifierId;
  final bool isSubTerminal;
  final ValueChanged<ModifierModel> onEdit;
  final ValueChanged<ModifierModel> onDelete;

  const ModifiersDataTable({
    super.key,
    required this.modifiers,
    required this.setCountByModifierId,
    required this.isSubTerminal,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    if (modifiers.isEmpty) {
      return _emptyPlaceholder(
        icon: Icons.tune_rounded,
        title: 'No modifiers found',
        subtitle: 'Use "Add Product -> Add Modifier" to create modifiers.',
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth < 760 ? 760.0 : constraints.maxWidth;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            child: Table(
              columnWidths: {
                0: const FlexColumnWidth(2.2), // Name
                1: const FlexColumnWidth(1.1), // Price
                2: const FlexColumnWidth(1.1), // Used In Sets
                3: const FlexColumnWidth(1.0), // Status
                if (!isSubTerminal) 4: const FixedColumnWidth(120), // Actions
              },
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: [
                TableRow(
                  decoration: const BoxDecoration(color: Color(0xFFFAFAFA)),
                  children: [
                    _hdrCell('MODIFIER', leftPad: 20),
                    _hdrCell('PRICE'),
                    _hdrCell('MODIFIER SETS'),
                    _hdrCell('STATUS'),
                    if (!isSubTerminal)
                      _hdrCell('ACTIONS', align: TextAlign.center),
                  ],
                ),
                for (final m in modifiers)
                  TableRow(
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      border: Border(
                        bottom: BorderSide(color: Color(0xFFF0F0F0)),
                      ),
                    ),
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: const Color(0xFFEFF6FF),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: const Color(0xFFBFDBFE),
                                ),
                              ),
                              child: const Icon(
                                Icons.tune_rounded,
                                size: 18,
                                color: Color(0xFF2563EB),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                m.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 14,
                        ),
                        child: Text(
                          '₹${m.price.toStringAsFixed(2)}',
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 14,
                        ),
                        child: Text(
                          '${setCountByModifierId[m.id] ?? 0} set(s)',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 14,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: _statusBadge(m.status, m.isActive),
                        ),
                      ),
                      if (!isSubTerminal)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 10,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _actionBtn(
                                icon: Icons.edit_outlined,
                                color: const Color(0xFF3B82F6),
                                tooltip: 'Edit Modifier',
                                onPressed: () => onEdit(m),
                              ),
                              const SizedBox(width: 4),
                              _actionBtn(
                                icon: Icons.delete_outline_rounded,
                                color: AppConstants.posRed,
                                tooltip: 'Delete Modifier',
                                onPressed: () => onDelete(m),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Data table rendering centralized Modifier Sets inside InventoryScreen.
class ModifierSetsDataTable extends StatelessWidget {
  final List<ModifierSetModel> modifierSets;
  final Map<int, ModifierModel> modifiersById;
  final Map<int, ProductModel> productsById;
  final bool isSubTerminal;
  final ValueChanged<ModifierSetModel> onEdit;
  final ValueChanged<ModifierSetModel> onDelete;

  const ModifierSetsDataTable({
    super.key,
    required this.modifierSets,
    required this.modifiersById,
    required this.productsById,
    required this.isSubTerminal,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    if (modifierSets.isEmpty) {
      return _emptyPlaceholder(
        icon: Icons.layers_outlined,
        title: 'No modifier sets found',
        subtitle:
            'Use "Add Product -> Add Modifier Set" to group modifiers and link products.',
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth < 900 ? 900.0 : constraints.maxWidth;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            child: Table(
              columnWidths: {
                0: const FlexColumnWidth(1.8), // Set Name
                1: const FlexColumnWidth(1.1), // Min / Max
                2: const FlexColumnWidth(1.3), // Products
                3: const FlexColumnWidth(1.6), // Modifiers
                4: const FlexColumnWidth(0.9), // Status
                if (!isSubTerminal) 5: const FixedColumnWidth(120), // Actions
              },
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              children: [
                TableRow(
                  decoration: const BoxDecoration(color: Color(0xFFFAFAFA)),
                  children: [
                    _hdrCell('MODIFIER SET', leftPad: 20),
                    _hdrCell('LIMITS'),
                    _hdrCell('PRODUCTS'),
                    _hdrCell('MODIFIERS'),
                    _hdrCell('STATUS'),
                    if (!isSubTerminal)
                      _hdrCell('ACTIONS', align: TextAlign.center),
                  ],
                ),
                for (final ms in modifierSets)
                  TableRow(
                    decoration: const BoxDecoration(
                      color: Color(0xFFFAF5FF),
                      border: Border(
                        bottom: BorderSide(color: Color(0xFFE9D5FF)),
                        left: BorderSide(color: Color(0xFF8B5CF6), width: 4),
                      ),
                    ),
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 14,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: const Color(0xFFF3E8FF),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: const Color(0xFFDDD6FE),
                                ),
                              ),
                              child: const Icon(
                                Icons.layers_rounded,
                                size: 18,
                                color: Color(0xFF7C3AED),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                ms.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 14,
                        ),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFFDDD6FE)),
                          ),
                          child: Text(
                            ms.rulesSummary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF6D28D9),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 14,
                        ),
                        child: Text(
                          _summarizeProducts(ms),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 14,
                        ),
                        child: Text(
                          _summarizeModifiers(ms),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 14,
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: _statusBadge(ms.status, ms.isActive),
                        ),
                      ),
                      if (!isSubTerminal)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 10,
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              _actionBtn(
                                icon: Icons.edit_outlined,
                                color: const Color(0xFF3B82F6),
                                tooltip: 'Edit Modifier Set',
                                onPressed: () => onEdit(ms),
                              ),
                              const SizedBox(width: 4),
                              _actionBtn(
                                icon: Icons.delete_outline_rounded,
                                color: AppConstants.posRed,
                                tooltip: 'Delete Modifier Set',
                                onPressed: () => onDelete(ms),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _summarizeProducts(ModifierSetModel ms) {
    if (ms.productIds.isEmpty) return 'No products linked';
    final names = ms.productIds
        .map((id) => productsById[id]?.name ?? 'Product #$id')
        .toList();
    if (names.length <= 2) return names.join(', ');
    return '${names.take(2).join(', ')} +${names.length - 2} more';
  }

  String _summarizeModifiers(ModifierSetModel ms) {
    final names = <String>[];
    for (final mid in ms.modifierIds) {
      final m = modifiersById[mid];
      if (m != null) {
        names.add(m.name);
      }
    }
    if (names.isEmpty && ms.inlineModifiers.isNotEmpty) {
      names.addAll(ms.inlineModifiers.map((m) => m.name));
    }
    if (names.isEmpty) return '${ms.modifierIds.length} modifier(s)';
    if (names.length <= 2) return names.join(', ');
    return '${names.take(2).join(', ')} +${names.length - 2} more';
  }
}

// ── Shared Visual Helpers matching InventoryScreen ──

Widget _buildDrawerHeader({
  required IconData icon,
  required String title,
  required String badgeLabel,
  required Color accent,
  required VoidCallback onClose,
}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0))),
    ),
    child: Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: accent, size: 22),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 2),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  badgeLabel,
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ),
        IconButton(
          onPressed: onClose,
          icon: const Icon(Icons.close_rounded, color: Color(0xFF6B7280)),
        ),
      ],
    ),
  );
}

Widget _buildDrawerFooter({
  required Color accent,
  required String saveLabel,
  required bool isSaving,
  required VoidCallback onCancel,
  required VoidCallback onSave,
}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: Color(0xFFF0F0F0))),
    ),
    child: Row(
      children: [
        Expanded(
          child: OutlinedButton(
            onPressed: onCancel,
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              side: const BorderSide(color: Color(0xFFE5E7EB)),
            ),
            child: Text(
              'Cancel',
              style: GoogleFonts.inter(color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: ElevatedButton(
            onPressed: isSaving ? null : onSave,
            style: ElevatedButton.styleFrom(
              backgroundColor: accent,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              elevation: 0,
            ),
            child: isSaving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : Text(
                    saveLabel,
                    style: GoogleFonts.inter(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
          ),
        ),
      ],
    ),
  );
}

Widget _fieldLabel(String text) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Text(
      text,
      style: GoogleFonts.inter(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: AppConstants.posTextDark,
      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
    ),
  );
}

InputDecoration _fieldDeco(String hint, {bool isActive = false}) {
  return InputDecoration(
    hintText: hint,
    hintStyle: GoogleFonts.inter(
      fontSize: 13,
      color: AppConstants.posTextLight,
    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
    filled: true,
    fillColor: isActive ? const Color(0xFFF0FDF4) : const Color(0xFFF9FAFB),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(
        color: isActive ? AppConstants.posGreen : const Color(0xFFE5E7EB),
        width: isActive ? 1.5 : 1.0,
      ),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(
        color: isActive ? AppConstants.posGreen : const Color(0xFFE5E7EB),
        width: isActive ? 1.5 : 1.0,
      ),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: const BorderSide(color: AppConstants.posGreen, width: 1.8),
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
  );
}

InputDecoration _searchDeco({
  required String hint,
  required TextEditingController ctrl,
  required bool isActive,
  required VoidCallback onClear,
}) {
  return InputDecoration(
    isDense: true,
    hintText: hint,
    hintStyle: GoogleFonts.inter(
      fontSize: 13,
      color: AppConstants.posTextLight,
    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
    prefixIcon: const Icon(
      Icons.search_rounded,
      size: 18,
      color: Color(0xFF9CA3AF),
    ),
    suffixIcon: ctrl.text.isNotEmpty
        ? IconButton(
            icon: const Icon(
              Icons.clear_rounded,
              size: 16,
              color: AppConstants.posTextMedium,
            ),
            onPressed: onClear,
          )
        : null,
    filled: true,
    fillColor: isActive ? const Color(0xFFF0FDF4) : const Color(0xFFF9FAFB),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(
        color: isActive ? AppConstants.posGreen : const Color(0xFFE5E7EB),
        width: isActive ? 1.5 : 1.0,
      ),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(
        color: isActive ? AppConstants.posGreen : const Color(0xFFE5E7EB),
        width: isActive ? 1.5 : 1.0,
      ),
    ),
  );
}

Widget _hdrCell(
  String label, {
  double leftPad = 10,
  TextAlign align = TextAlign.left,
}) {
  return Padding(
    padding: EdgeInsets.symmetric(horizontal: leftPad, vertical: 14),
    child: Text(
      label,
      textAlign: align,
      style: GoogleFonts.inter(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: AppConstants.posTextMedium,
        letterSpacing: 0.5,
      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
    ),
  );
}

Widget _statusBadge(String status, bool isActive) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: isActive ? AppConstants.posGreenLight : const Color(0xFFF3F4F6),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      status,
      style: GoogleFonts.inter(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: isActive ? AppConstants.posGreen : const Color(0xFF6B7280),
      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
    ),
  );
}

Widget _actionBtn({
  required IconData icon,
  required Color color,
  required String tooltip,
  required VoidCallback onPressed,
}) {
  return Tooltip(
    message: tooltip,
    child: InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: 34,
        height: 34,
        child: Icon(icon, size: 18, color: color),
      ),
    ),
  );
}

Widget _emptyPlaceholder({
  required IconData icon,
  required String title,
  required String subtitle,
}) {
  return Container(
    padding: const EdgeInsets.all(40),
    alignment: Alignment.center,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 44, color: AppConstants.posTextLight),
        const SizedBox(height: 12),
        Text(
          title,
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w700,
            fontSize: 15,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    ),
  );
}
