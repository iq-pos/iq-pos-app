import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../state/stock_store.dart';

/// Popup modal for choosing a product's attribute options (e.g. Size, Colour)
/// when the cashier taps a variable product card in Quick Sale or Dine-In.
class VariationSelectionDialog extends StatefulWidget {
  final ProductModel product;
  final String Function(double) formatCurrency;

  const VariationSelectionDialog({
    super.key,
    required this.product,
    required this.formatCurrency,
  });

  static Future<ProductVariationModel?> show(
    BuildContext context, {
    required ProductModel product,
    required String Function(double) formatCurrency,
  }) {
    return showDialog<ProductVariationModel>(
      context: context,
      barrierDismissible: false,
      builder: (_) => VariationSelectionDialog(
        product: product,
        formatCurrency: formatCurrency,
      ),
    );
  }

  @override
  State<VariationSelectionDialog> createState() =>
      _VariationSelectionDialogState();
}

class _VariationSelectionDialogState extends State<VariationSelectionDialog> {
  late final List<_AttrGroup> _groups;
  final Map<int, int> _selectedOptionByAttr = {};

  @override
  void initState() {
    super.initState();
    _groups = _buildGroups(widget.product);
    final def = widget.product.defaultVariation;
    if (def != null) {
      for (final o in def.options) {
        _selectedOptionByAttr[o.attributeId] = o.optionId;
      }
    }
    for (final g in _groups) {
      if (!_selectedOptionByAttr.containsKey(g.attributeId) &&
          g.options.isNotEmpty) {
        _selectedOptionByAttr[g.attributeId] = g.options.first.optionId;
      }
    }
  }

  List<_AttrGroup> _buildGroups(ProductModel product) {
    final map = <int, _AttrGroup>{};
    for (final a in product.variationAttributes) {
      map[a.id] = _AttrGroup(
        attributeId: a.id,
        attributeName: a.name,
        options: [],
      );
    }
    for (final v in product.variations) {
      if (!v.isActive) continue;
      for (final o in v.options) {
        final g = map.putIfAbsent(
          o.attributeId,
          () => _AttrGroup(
            attributeId: o.attributeId,
            attributeName: o.attributeName.isNotEmpty
                ? o.attributeName
                : 'Option ${o.attributeId}',
            options: [],
          ),
        );
        if (!g.options.any((ex) => ex.optionId == o.optionId)) {
          g.options.add(o);
        }
      }
    }
    // Include attributes from product.variationAttributes even if ordering comes from active variations
    if (map.isEmpty && product.variations.isNotEmpty) {
      for (final v in product.variations) {
        for (final o in v.options) {
          final g = map.putIfAbsent(
            o.attributeId,
            () => _AttrGroup(
              attributeId: o.attributeId,
              attributeName: o.attributeName.isNotEmpty
                  ? o.attributeName
                  : 'Option ${o.attributeId}',
              options: [],
            ),
          );
          if (!g.options.any((ex) => ex.optionId == o.optionId)) {
            g.options.add(o);
          }
        }
      }
    }
    return map.values.where((g) => g.options.isNotEmpty).toList(growable: false);
  }

  ProductVariationModel? get _matchedVariation {
    final active = widget.product.activeVariations;
    if (_groups.isEmpty) {
      return active.isNotEmpty ? active.first : null;
    }
    for (final v in active) {
      final allMatch = _groups.every((g) {
        final selOptId = _selectedOptionByAttr[g.attributeId];
        return v.options.any(
          (o) => o.attributeId == g.attributeId && o.optionId == selOptId,
        );
      });
      if (allMatch) return v;
    }
    return null;
  }

  bool _isOptionReachable(int attributeId, int optionId) {
    final active = widget.product.activeVariations;
    return active.any((v) {
      final hasThis = v.options.any(
        (o) => o.attributeId == attributeId && o.optionId == optionId,
      );
      if (!hasThis) return false;
      for (final entry in _selectedOptionByAttr.entries) {
        if (entry.key == attributeId) continue;
        final matchesOther = v.options.any(
          (o) => o.attributeId == entry.key && o.optionId == entry.value,
        );
        if (!matchesOther) return false;
      }
      return true;
    });
  }

  static Color? _parseHexColor(String? hex) {
    if (hex == null || hex.trim().isEmpty) return null;
    var raw = hex.trim().replaceFirst('#', '');
    if (raw.length == 3) {
      raw = raw.split('').map((c) => '$c$c').join();
    }
    if (raw.length == 6) raw = 'FF$raw';
    final parsed = int.tryParse(raw, radix: 16);
    return parsed != null ? Color(parsed) : null;
  }

  @override
  Widget build(BuildContext context) {
    final matched = _matchedVariation;
    final canAdd = matched != null &&
        StockStore.instance.isProductSellable(widget.product, variation: matched);
    final isMatchedOos = matched != null &&
        StockStore.instance.isProductOutOfStock(widget.product, variation: matched);
    final matchedStock = matched != null
        ? StockStore.instance.effectiveAvailableStock(
            widget.product,
            variation: matched,
          )
        : null;

    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 16, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
      actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      title: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: const Color(0xFFF3E8FF),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(
              Icons.style_rounded,
              color: Color(0xFF7C3AED),
              size: 19,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.product.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                Text(
                  'Select product variation',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).pop(null),
            icon: const Icon(Icons.close, size: 20),
          ),
        ],
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_groups.isNotEmpty)
                ..._groups.map((group) {
                  final selId = _selectedOptionByAttr[group.attributeId];
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          group.attributeName,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: group.options.map((opt) {
                            final isSelected = selId == opt.optionId;
                            final reachable = _isOptionReachable(
                              group.attributeId,
                              opt.optionId,
                            );
                            final swatch = _parseHexColor(opt.colorHex);
                            return InkWell(
                              borderRadius: BorderRadius.circular(9),
                              onTap: () {
                                setState(() {
                                  _selectedOptionByAttr[group.attributeId] =
                                      opt.optionId;
                                });
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 120),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? const Color(0xFF7C3AED)
                                      : reachable
                                          ? const Color(0xFFF9FAFB)
                                          : const Color(0xFFF3F4F6),
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                    color: isSelected
                                        ? const Color(0xFF6D28D9)
                                        : reachable
                                            ? const Color(0xFFD1D5DB)
                                            : const Color(0xFFE5E7EB),
                                    width: isSelected ? 1.5 : 1,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (swatch != null) ...[
                                      Container(
                                        width: 12,
                                        height: 12,
                                        decoration: BoxDecoration(
                                          color: swatch,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: isSelected
                                                ? Colors.white
                                                : Colors.black26,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                    Text(
                                      opt.optionName,
                                      style: GoogleFonts.inter(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                        color: isSelected
                                            ? Colors.white
                                            : reachable
                                                ? AppConstants.posTextDark
                                                : AppConstants.posTextLight,
                                        decoration: reachable
                                            ? null
                                            : TextDecoration.lineThrough,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  );
                }),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: matched == null
                      ? const Color(0xFFFEF2F2)
                      : !canAdd
                          ? const Color(0xFFFFFBEB)
                          : const Color(0xFFF0FDF4),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: matched == null
                        ? const Color(0xFFFECACA)
                        : !canAdd
                            ? const Color(0xFFFDE68A)
                            : const Color(0xFFBBF7D0),
                  ),
                ),
                child: matched == null
                    ? Text(
                        'This combination is not configured for sale.',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: Colors.red.shade700,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      )
                    : Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  matched.displayLabel,
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppConstants.posTextDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'SKU: ${matched.sku}${matched.barcode != null ? '  •  Barcode: ${matched.barcode}' : ''}',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    color: AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  isMatchedOos
                                      ? 'Out of Stock'
                                      : matched.trackStock
                                          ? '${matchedStock ?? 0} in stock'
                                          : 'Unlimited stock',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: isMatchedOos
                                        ? Colors.red.shade700
                                        : AppConstants.posGreen,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ],
                            ),
                          ),
                          Text(
                            widget.formatCurrency(matched.price),
                            style: GoogleFonts.inter(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppConstants.posGreen,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: Text(
            'Cancel',
            style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
        ElevatedButton.icon(
          onPressed: canAdd ? () => Navigator.of(context).pop(matched) : null,
          icon: const Icon(Icons.add_shopping_cart_rounded, size: 18),
          label: Text(
            canAdd ? 'Add to Cart' : 'Unavailable',
            style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF7C3AED),
            foregroundColor: Colors.white,
            disabledBackgroundColor: Colors.grey.shade300,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          ),
        ),
      ],
    );
  }
}

class _AttrGroup {
  final int attributeId;
  final String attributeName;
  final List<VariationOptionModel> options;

  _AttrGroup({
    required this.attributeId,
    required this.attributeName,
    required this.options,
  });
}
