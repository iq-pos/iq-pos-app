import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/category_model.dart';
import '../services/category_service.dart';
import '../state/product_catalog.dart';
import '../utils/api_error_helper.dart';
import '../widgets/api_error_dialog.dart';
import '../widgets/app_dropdown.dart';
import '../widgets/custom_on_screen_keyboard.dart';

/// Opens the Category Popup Dialog.
/// When the user taps an input field inside the popup:
/// - The popup shifts/positions to the left.
/// - The custom keyboard opens on the right side.
/// - Neither overlaps or covers the other.
Future<void> showCategoryDialog({
  required BuildContext context,
  CategoryModel? category,
  required VoidCallback onCategorySaved,
  required Function(String message, {bool isError}) showSnackBar,
}) async {
  await showDialog(
    context: context,
    barrierDismissible: false,
    barrierColor: Colors.black.withValues(alpha: 0.5),
    builder: (ctx) => CategoryDialog(
      category: category,
      onCategorySaved: onCategorySaved,
      showSnackBar: showSnackBar,
    ),
  );
}

class CategoryDialog extends StatefulWidget {
  final CategoryModel? category;
  final VoidCallback onCategorySaved;
  final Function(String message, {bool isError}) showSnackBar;

  const CategoryDialog({
    super.key,
    this.category,
    required this.onCategorySaved,
    required this.showSnackBar,
  });

  @override
  State<CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<CategoryDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;
  late String _status;
  final _formKey = GlobalKey<FormState>();
  bool _isSaving = false;

  // Custom On-Screen Keyboard State (Right Side)
  bool _isKeyboardOpen = false;
  TextEditingController? _activeCtrl;
  String _activeLabel = '';

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.category?.name ?? '');
    _descCtrl = TextEditingController(text: widget.category?.description ?? '');
    _status = widget.category?.status ?? 'Active';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  void _activateKeyboard({
    required TextEditingController controller,
    required String label,
  }) {
    setState(() {
      _activeCtrl = controller;
      _activeLabel = label;
      _isKeyboardOpen = true;
    });
  }

  void _hideKeyboard() {
    setState(() {
      _isKeyboardOpen = false;
      _activeCtrl = null;
      _activeLabel = '';
    });
  }

  void _goToNextField() {
    if (_activeCtrl == _nameCtrl) {
      _activateKeyboard(controller: _descCtrl, label: 'Description');
    } else {
      _activateKeyboard(controller: _nameCtrl, label: 'Category Name');
    }
  }

  void _goToPrevField() {
    if (_activeCtrl == _descCtrl) {
      _activateKeyboard(controller: _nameCtrl, label: 'Category Name');
    } else {
      _activateKeyboard(controller: _descCtrl, label: 'Description');
    }
  }

  Future<void> _handleSave() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isSaving = true);

    final isEditing = widget.category != null;
    late final Map<String, dynamic> res;
    try {
      res = isEditing
          ? await CategoryService.instance.updateCategory(
              id: widget.category!.id,
              name: _nameCtrl.text.trim(),
              description: _descCtrl.text.trim(),
              status: _status,
            )
          : await CategoryService.instance.addCategory(
              name: _nameCtrl.text.trim(),
              description: _descCtrl.text.trim(),
              status: _status,
            );
    } catch (e) {
      res = ApiErrorHelper.fromException(e);
    }

    if (!mounted) return;

    if (res['success'] == true) {
      Navigator.of(context, rootNavigator: true).pop();
      final saved = res['category'];
      if (saved is Map) {
        ProductCatalog.instance.saveCategory(
          CategoryModel.fromJson(Map<String, dynamic>.from(saved)),
        );
      }
      // Automatically trigger Header Refresh to fetch complete latest data,
      // update SQLite DB, shared catalog state, and refresh all screens.
      unawaited(ProductCatalog.instance.refresh());

      widget.showSnackBar(
        ApiErrorHelper.sanitizeSuccessMessage(
          res['message'],
          isEditing ? 'Category updated!' : 'Category added successfully!',
        ),
      );
      widget.onCategorySaved();
    } else {
      setState(() => _isSaving = false);
      await showApiErrorPopupFromResult(context, res);
    }
  }

  InputDecoration _inputDeco(String hint, {bool isActive = false}) {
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

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.category != null;
    final screenHeight = MediaQuery.of(context).size.height;
    final popupMaxHeight = screenHeight * 0.92;
    // Keyboard occupies ~80% of the popup available height
    final keyboardHeight = (popupMaxHeight * 0.80).clamp(440.0, 580.0);
    final calculatedKeyHeight = ((keyboardHeight - 130) / 5).clamp(50.0, 62.0);

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
        child: Center(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // ── LEFT SIDE: Category Form Popup Card (100% popup height) ──
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: _isKeyboardOpen ? 430 : 480,
                    maxHeight: popupMaxHeight,
                  ),
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x26000000),
                          blurRadius: 28,
                          offset: Offset(0, 10),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Header
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 18, 16, 14),
                          child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: AppConstants.posGreenLight,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  isEditing ? Icons.edit_rounded : Icons.add_rounded,
                                  color: AppConstants.posGreen,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      isEditing ? 'Edit Category' : 'Add New Category',
                                      style: GoogleFonts.inter(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w700,
                                        color: AppConstants.posTextDark,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      isEditing
                                          ? 'Modify existing category details'
                                          : 'Create a new category for products',
                                      style: GoogleFonts.inter(
                                        fontSize: 11,
                                        color: AppConstants.posTextMedium,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                onPressed: _isSaving ? null : () => Navigator.pop(context),
                                icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF9CA3AF)),
                                splashRadius: 18,
                              ),
                            ],
                          ),
                        ),
                        const Divider(height: 1, color: Color(0xFFF0F0F0)),

                        // Form Body
                        Flexible(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(20),
                            child: Form(
                              key: _formKey,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // Category Name (Required)
                                  Row(
                                    children: [
                                      Text(
                                        'Category Name *',
                                        style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: AppConstants.posTextDark,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                      if (_isKeyboardOpen && _activeCtrl == _nameCtrl)
                                        Container(
                                          margin: const EdgeInsets.only(left: 8),
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: AppConstants.posGreenLight,
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            'EDITING',
                                            style: GoogleFonts.inter(
                                              fontSize: 9,
                                              fontWeight: FontWeight.w800,
                                              color: AppConstants.posGreen,
                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  TextFormField(
                                    controller: _nameCtrl,
                                    keyboardType: TextInputType.none,
                                    showCursor: true,
                                    onTap: () => _activateKeyboard(
                                      controller: _nameCtrl,
                                      label: 'Category Name',
                                    ),
                                    style: GoogleFonts.inter(
                                      fontSize: 14,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    decoration: _inputDeco(
                                      'e.g. Main Course, Beverages',
                                      isActive: _isKeyboardOpen && _activeCtrl == _nameCtrl,
                                    ),
                                    validator: (v) {
                                      if (v == null || v.trim().isEmpty) {
                                        return 'Category name is required';
                                      }
                                      return null;
                                    },
                                  ),
                                  const SizedBox(height: 16),

                                  // Description (Optional)
                                  Row(
                                    children: [
                                      Text(
                                        'Description (Optional)',
                                        style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: AppConstants.posTextDark,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                      if (_isKeyboardOpen && _activeCtrl == _descCtrl)
                                        Container(
                                          margin: const EdgeInsets.only(left: 8),
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: AppConstants.posGreenLight,
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            'EDITING',
                                            style: GoogleFonts.inter(
                                              fontSize: 9,
                                              fontWeight: FontWeight.w800,
                                              color: AppConstants.posGreen,
                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  TextFormField(
                                    controller: _descCtrl,
                                    maxLines: 2,
                                    keyboardType: TextInputType.none,
                                    showCursor: true,
                                    onTap: () => _activateKeyboard(
                                      controller: _descCtrl,
                                      label: 'Description',
                                    ),
                                    style: GoogleFonts.inter(
                                      fontSize: 14,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    decoration: _inputDeco(
                                      'Brief description of category...',
                                      isActive: _isKeyboardOpen && _activeCtrl == _descCtrl,
                                    ),
                                  ),
                                  const SizedBox(height: 16),

                                  // Status Dropdown
                                  Text(
                                    'Status',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                  const SizedBox(height: 6),
                                  AppDropdown<String>(
                                    value: _status,
                                    hint: 'Select status',
                                    icon: Icons.toggle_on_rounded,
                                    items: const [
                                      AppDropdownItem(value: 'Active', label: 'Active'),
                                      AppDropdownItem(value: 'Inactive', label: 'Inactive'),
                                    ],
                                    onChanged: (val) => setState(() => _status = val),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),

                        // Actions Footer
                        const Divider(height: 1, color: Color(0xFFF0F0F0)),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                onPressed: _isSaving ? null : () => Navigator.pop(context),
                                child: Text(
                                  'Cancel',
                                  style: GoogleFonts.inter(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                              const SizedBox(width: 12),
                              ElevatedButton(
                                onPressed: _isSaving ? null : _handleSave,
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppConstants.posGreen,
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 22,
                                    vertical: 12,
                                  ),
                                ),
                                child: _isSaving
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          color: Colors.white,
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : Text(
                                        isEditing ? 'Save Changes' : 'Add Category',
                                        style: GoogleFonts.inter(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // ── RIGHT SIDE: Custom On-Screen Keyboard (~80% height) ──
                if (_isKeyboardOpen && _activeCtrl != null) ...[
                  const SizedBox(width: 20),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: 720,
                      maxHeight: keyboardHeight,
                    ),
                    child: CustomOnScreenKeyboard(
                      controller: _activeCtrl!,
                      fieldLabel: _activeLabel,
                      isNumeric: false,
                      keyHeight: calculatedKeyHeight,
                      onNext: _goToNextField,
                      onPrev: _goToPrevField,
                      onClose: _hideKeyboard,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
