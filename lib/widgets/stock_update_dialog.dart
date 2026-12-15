import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../constants/app_constants.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../services/product_service.dart';
import '../services/variation_service.dart';
import '../state/product_catalog.dart';
import '../utils/api_error_helper.dart';
import '../utils/currency.dart';
import 'api_error_dialog.dart';
import 'product_image.dart';

/// Modal dialog allowing staff to view and modify inventory stock quantity
/// or toggle stock tracking on/off for a single product.
class StockUpdateDialog extends StatefulWidget {
  final ProductModel product;
  final VoidCallback? onUpdated;

  const StockUpdateDialog({
    super.key,
    required this.product,
    this.onUpdated,
  });

  static Future<void> show(
    BuildContext context,
    ProductModel product, {
    VoidCallback? onUpdated,
  }) {
    return showDialog(
      context: context,
      barrierDismissible: true,
      builder: (_) => StockUpdateDialog(
        product: product,
        onUpdated: onUpdated,
      ),
    );
  }

  @override
  State<StockUpdateDialog> createState() => _StockUpdateDialogState();
}

class _StockUpdateDialogState extends State<StockUpdateDialog> {
  ProductVariationModel? _selectedVariation;
  late bool _trackStock;
  late int _quantity;
  late TextEditingController _qtyController;
  bool _isSaving = false;
  String? _errorMessage;

  static const Color _primaryGreen = AppConstants.posGreen;

  @override
  void initState() {
    super.initState();
    if (widget.product.hasVariationOptions) {
      _selectedVariation =
          widget.product.defaultVariation ?? widget.product.variations.first;
      _trackStock = _selectedVariation!.trackStock;
      _quantity = _selectedVariation!.stock ?? 0;
    } else {
      _trackStock = widget.product.trackStock;
      _quantity = widget.product.stock ?? 0;
    }
    _qtyController = TextEditingController(text: '$_quantity');
  }

  @override
  void dispose() {
    _qtyController.dispose();
    super.dispose();
  }

  void _onQtyChanged(String value) {
    final parsed = int.tryParse(value.trim());
    if (parsed != null && parsed >= 0) {
      setState(() {
        _quantity = parsed;
        _errorMessage = null;
      });
    }
  }

  void _stepQuantity(int delta) {
    setState(() {
      _quantity = (_quantity + delta).clamp(0, 999999);
      _qtyController.text = '$_quantity';
      _errorMessage = null;
    });
  }

  Future<void> _submit() async {
    if (_trackStock) {
      final parsed = int.tryParse(_qtyController.text.trim());
      if (parsed == null || parsed < 0) {
        setState(() {
          _errorMessage = 'Please enter a valid non-negative stock quantity.';
        });
        return;
      }
      _quantity = parsed;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
    });

    try {
      final selVar = _selectedVariation;
      if (selVar != null) {
        await VariationService.instance.adjustVariationStock(
          variationId: selVar.id,
          stock: _quantity,
        );
        if (!mounted) return;
        final newStockStatus = _quantity > 0 ? 'InStock' : 'OutOfStock';
        await ProductCatalog.instance.applyStockUpdates([
          {
            'product_id': widget.product.id,
            'variation_id': selVar.id,
            'stock': _quantity,
            'track_stock': true,
            'stock_status': newStockStatus,
          }
        ]);
        widget.onUpdated?.call();
        if (mounted) {
          Navigator.of(context).pop();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Stock updated for ${selVar.displayLabel}!',
              ),
              backgroundColor: const Color(0xFF149B70),
              duration: const Duration(seconds: 2),
            ),
          );
        }
        return;
      }

      final res = await ProductService.instance.adjustStock(
        id: widget.product.id,
        newStock: _trackStock ? _quantity : null,
        trackStock: _trackStock,
      );

      if (!mounted) return;

      if (res['success'] == true) {
        final newStockStatus = _trackStock
            ? (_quantity > 0 ? 'InStock' : 'OutOfStock')
            : 'InStock';

        // Update in-memory catalog and SQLite cache immediately
        await ProductCatalog.instance.applyStockUpdates([
          {
            'product_id': widget.product.id,
            'stock': _trackStock ? _quantity : null,
            'track_stock': _trackStock,
            'stock_status': newStockStatus,
          }
        ]);

        widget.onUpdated?.call();

        if (mounted) {
          Navigator.of(context).pop();
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Stock updated successfully!'),
              backgroundColor: Color(0xFF149B70),
              duration: Duration(seconds: 2),
            ),
          );
        }
      } else {
        setState(() {
          _isSaving = false;
        });
        await showApiErrorPopupFromResult(context, res);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
        await showApiErrorPopupFromResult(context, ApiErrorHelper.fromException(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.product;
    final currentStockDisplay = product.trackStock
        ? '${product.stock ?? 0}'
        : 'Disabled (Unlimited)';

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      elevation: 12,
      child: Theme(
        data: Theme.of(context).copyWith(
          inputDecorationTheme: const InputDecorationTheme(
            filled: true,
            fillColor: Colors.white,
          ),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text(
                      'Update Stock',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: AppConstants.posTextDark,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded, size: 20, color: AppConstants.posTextMedium),
                      splashRadius: 18,
                      onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Product Info Card
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppConstants.posBackground,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppConstants.posBorder),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 65,
                        height: 65,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppConstants.posBorder),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: ProductImage(
                          product: product,
                          fit: BoxFit.contain,
                          fallback: const Center(
                            child: Icon(
                              Icons.inventory_2_outlined,
                              color: _primaryGreen,
                              size: 28,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              product.name,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: AppConstants.posTextDark,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              formatCurrency(product.price),
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posGreenDark,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Current Stock: $currentStockDisplay',
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppConstants.posTextMedium,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                if (product.hasVariationOptions) ...[
                  DropdownButtonFormField<int>(
                    value: _selectedVariation?.id,
                    decoration: const InputDecoration(
                      labelText: 'Select Variation',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: product.variations
                        .map(
                          (v) => DropdownMenuItem<int>(
                            value: v.id,
                            child: Text(
                              '${v.displayLabel} (${v.trackStock ? '${v.stock ?? 0} qty' : 'Unlimited'})',
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: _isSaving
                        ? null
                        : (vId) {
                            if (vId == null) return;
                            final chosen = product.findVariationById(vId);
                            if (chosen == null) return;
                            setState(() {
                              _selectedVariation = chosen;
                              _trackStock = true;
                              _quantity = chosen.stock ?? 0;
                              _qtyController.text = '$_quantity';
                              _errorMessage = null;
                            });
                          },
                  ),
                  const SizedBox(height: 14),
                ],

                // Enable/Disable Stock Tracking Toggle
                if (!product.hasVariationOptions)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppConstants.posBorder),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Enable Stock Tracking',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posTextDark,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _trackStock
                                  ? 'Track available inventory count'
                                  : 'Stock tracking disabled (Unlimited)',
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppConstants.posTextMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: _trackStock,
                        activeThumbColor: _primaryGreen,
                        activeTrackColor: AppConstants.posGreenLight,
                        onChanged: _isSaving
                            ? null
                            : (val) {
                                setState(() {
                                  _trackStock = val;
                                  _errorMessage = null;
                                });
                              },
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),

                // Quantity Input Section (when stock tracking is enabled)
                if (_trackStock) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'New Stock Quantity',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posTextDark,
                        ),
                      ),
                      _buildStatusPill(_quantity),
                    ],
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    '0 is allowed (0 marks product as Out of Stock)',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppConstants.posTextLight,
                    ),
                  ),
                  const SizedBox(height: 8),

                  // Stepper + Text Input
                  Row(
                    children: [
                      _buildStepperBtn(
                        icon: Icons.remove,
                        onTap: _isSaving || _quantity <= 0
                            ? null
                            : () => _stepQuantity(-1),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 42,
                          child: TextField(
                            controller: _qtyController,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            cursorColor: _primaryGreen,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: AppConstants.posTextDark,
                            ),
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            onChanged: _onQtyChanged,
                            decoration: InputDecoration(
                              filled: true,
                              fillColor: Colors.white,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: AppConstants.posBorderMedium),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: AppConstants.posBorderMedium),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: const BorderSide(color: _primaryGreen, width: 2),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _buildStepperBtn(
                        icon: Icons.add,
                        onTap: _isSaving ? null : () => _stepQuantity(1),
                      ),
                    ],
                  ),
                ] else ...[
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppConstants.posGreenBorder),
                    ),
                    child: const Row(
                      children: [
                        Icon(Icons.all_inclusive_rounded, color: _primaryGreen, size: 20),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Unlimited inventory. Sales will not deduct stock count, and this product remains In Stock.',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppConstants.posGreenDark,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                if (_errorMessage != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _errorMessage!,
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFFD60018),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],

                const SizedBox(height: 22),

                // Action Buttons
                Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: TextButton(
                          onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
                          style: TextButton.styleFrom(
                            backgroundColor: AppConstants.posBackground,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                              side: const BorderSide(color: AppConstants.posBorderMedium),
                            ),
                          ),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(
                              color: AppConstants.posTextDark,
                              fontWeight: FontWeight.w600,
                              fontSize: 13,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: SizedBox(
                        height: 40,
                        child: ElevatedButton(
                          onPressed: _isSaving ? null : _submit,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _primaryGreen,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          child: _isSaving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text(
                                  'Update Stock',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStepperBtn({
    required IconData icon,
    required VoidCallback? onTap,
  }) {
    return SizedBox(
      width: 42,
      height: 42,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          side: const BorderSide(color: AppConstants.posBorderMedium),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          backgroundColor: Colors.white,
        ),
        child: Icon(icon, size: 18, color: AppConstants.posTextDark),
      ),
    );
  }

  Widget _buildStatusPill(int stock) {
    final String label;
    final Color bgColor;
    final Color textColor;
    final Color borderColor;

    if (stock == 0) {
      label = '! Out of Stock';
      bgColor = const Color(0xFFFFF0F2);
      textColor = const Color(0xFFDF252E);
      borderColor = const Color(0xFFFFD5DC);
    } else if (stock <= 10) {
      label = '⚠ Low Stock';
      bgColor = const Color(0xFFFFF4E8);
      textColor = const Color(0xFFD75A00);
      borderColor = const Color(0xFFFFE2C3);
    } else {
      label = '✓ In Stock';
      bgColor = AppConstants.posGreenLight;
      textColor = AppConstants.posGreenDark;
      borderColor = AppConstants.posGreenBorder;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: textColor,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

