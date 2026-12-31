import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/modifier_model.dart';
import '../models/product_model.dart';
import '../models/product_modifier_model.dart';

/// Format canonical `product_name` multiline text matching backend & kitchen printers.
String formatOrderItemDisplayName({
  required ProductModel product,
  String? variationLabel,
  required List<SelectedModifierEntry> modifierEntries,
  required List<SelectedComboItemConfig> comboSelections,
  required String Function(double) formatPrice,
}) {
  final trimmedVar = variationLabel?.trim() ?? '';
  final baseTitle =
      trimmedVar.isNotEmpty ? '${product.name} ($trimmedVar)' : product.name;
  final buf = StringBuffer(baseTitle);
  if (product.isCombo && (comboSelections.isNotEmpty || product.comboItems.isNotEmpty)) {
    if (comboSelections.isNotEmpty) {
      for (final ci in comboSelections) {
        buf.write('\n> ${ci.includedProduct.name}');
        for (final m in ci.selectedModifiers) {
          final qtySuffix = m.quantity > 1 ? ' x${m.quantity}' : '';
          final priceNote = m.unitPrice > 0
              ? ' (+${formatPrice(m.totalPerParentUnit)})'
              : '';
          buf.write('\n  • ${m.modifierName}$qtySuffix$priceNote');
        }
      }
    } else {
      for (final ci in product.comboItems) {
        buf.write('\n> ${ci.name}');
      }
    }
    return buf.toString();
  }

  if (modifierEntries.isNotEmpty) {
    for (final m in modifierEntries) {
      final qtySuffix = m.quantity > 1 ? ' (x${m.quantity})' : '';
      final priceNote = m.unitPrice > 0
          ? ' (+${formatPrice(m.totalPerParentUnit)})'
          : '';
      buf.write('\n• ${m.modifierName}$qtySuffix$priceNote');
    }
  }
  return buf.toString();
}

/// Serializes normal-product modifiers (either structured [modifierEntries]
/// or legacy [selectedModifiers]) into backend order payload JSON.
List<Map<String, dynamic>>? buildOrderItemModifiersPayload({
  required bool isCombo,
  required List<SelectedModifierEntry> modifierEntries,
  required List<ProductModifierModel> selectedModifiers,
  List<ProductModifierModel>? originalLegacyModifiers,
}) {
  if (isCombo) return null;
  if (modifierEntries.isNotEmpty) {
    return modifierEntries.map((m) => m.toOrderJson()).toList();
  }
  if (selectedModifiers.isEmpty) return null;

  final origByName = <String, double>{};
  if (originalLegacyModifiers != null) {
    for (final om in originalLegacyModifiers) {
      origByName.putIfAbsent(om.name, () => om.price);
    }
  }

  final counts = <String, ({ProductModifierModel mod, int qty})>{};
  for (final m in selectedModifiers) {
    final prev = counts[m.name];
    counts[m.name] = (mod: m, qty: (prev?.qty ?? 0) + 1);
  }
  return counts.values.map((e) {
    final modId = e.mod.id;
    final origPrice = origByName[e.mod.name];
    return {
      if (modId != null && modId > 0) 'modifier_id': modId,
      'modifier_name': e.mod.name,
      'unit_price': e.mod.price,
      if (origPrice != null) ...{
        'original_unit_price': origPrice,
        'override_unit_price': e.mod.price,
      },
      'quantity': e.qty,
    };
  }).toList();
}

/// Shared widget rendering a single Modifier Set with Min/Max enforcement and `- qty +` steppers
/// allowing the same modifier to be selected multiple times up to `maxSelection`.
class _ModifierSetSection extends StatelessWidget {
  final ResolvedModifierSet resolvedSet;
  final Map<int, int> quantitiesByModifierId;
  final ValueChanged<Map<int, int>> onChanged;
  final String Function(double) formatCurrency;
  final String? validationError;

  const _ModifierSetSection({
    required this.resolvedSet,
    required this.quantitiesByModifierId,
    required this.onChanged,
    required this.formatCurrency,
    this.validationError,
  });

  int get _totalSelected => quantitiesByModifierId.values.fold(0, (s, q) => s + q);

  @override
  Widget build(BuildContext context) {
    final total = _totalSelected;
    final maxSel = resolvedSet.maxSelection;
    final minSel = resolvedSet.minSelection;
    final isRequiredUnmet = total < minSel;
    final atMax = total >= maxSel;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: validationError != null
              ? AppConstants.posRed
              : isRequiredUnmet
                  ? const Color(0xFFF59E0B)
                  : const Color(0xFFE2E8F0),
          width: validationError != null ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  resolvedSet.name,
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: minSel > 0
                      ? (total >= minSel
                          ? const Color(0xFFDCFCE7)
                          : const Color(0xFFFEF3C7))
                      : const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${resolvedSet.rulesSummary} ($total/$maxSel)',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: minSel > 0
                        ? (total >= minSel
                            ? const Color(0xFF15803D)
                            : const Color(0xFFB45309))
                        : const Color(0xFF1D4ED8),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          if (validationError != null) ...[
            const SizedBox(height: 6),
            Text(
              validationError!,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AppConstants.posRed,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
          const SizedBox(height: 8),
          ...resolvedSet.modifiers.map((mod) {
            final qty = quantitiesByModifierId[mod.id] ?? 0;
            final canIncrement = !atMax;
            final canDecrement = qty > 0;

            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: qty > 0 ? const Color(0xFFF3E8FF) : Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: qty > 0
                      ? const Color(0xFF8B5CF6)
                      : const Color(0xFFE5E7EB),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        final next = Map<int, int>.from(quantitiesByModifierId);
                        if (maxSel == 1) {
                          if (qty > 0) {
                            next.remove(mod.id);
                          } else {
                            next.clear();
                            next[mod.id] = 1;
                          }
                        } else if (canIncrement) {
                          next[mod.id] = qty + 1;
                        } else if (qty > 0) {
                          next[mod.id] = qty - 1;
                          if (next[mod.id]! <= 0) next.remove(mod.id);
                        }
                        onChanged(next);
                      },
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            mod.name,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          Text(
                            mod.price > 0
                                ? '+${formatCurrency(mod.price)}'
                                : 'No extra charge',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _StepperBtn(
                        icon: Icons.remove,
                        enabled: canDecrement,
                        onTap: () {
                          final next = Map<int, int>.from(quantitiesByModifierId);
                          final updated = qty - 1;
                          if (updated <= 0) {
                            next.remove(mod.id);
                          } else {
                            next[mod.id] = updated;
                          }
                          onChanged(next);
                        },
                      ),
                      SizedBox(
                        width: 32,
                        child: Text(
                          '$qty',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: qty > 0
                                ? const Color(0xFF7C3AED)
                                : AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      _StepperBtn(
                        icon: Icons.add,
                        enabled: canIncrement,
                        highlighted: true,
                        onTap: () {
                          final next = Map<int, int>.from(quantitiesByModifierId);
                          next[mod.id] = qty + 1;
                          onChanged(next);
                        },
                      ),
                    ],
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _StepperBtn extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final bool highlighted;
  final VoidCallback onTap;

  const _StepperBtn({
    required this.icon,
    required this.enabled,
    required this.onTap,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    final bg = !enabled
        ? const Color(0xFFF1F5F9)
        : highlighted
            ? const Color(0xFFEDE9FE)
            : Colors.white;
    final border = !enabled
        ? const Color(0xFFE2E8F0)
        : highlighted
            ? const Color(0xFFC4B5FD)
            : const Color(0xFFD1D5DB);
    final fg = !enabled
        ? const Color(0xFFCBD5E1)
        : highlighted
            ? const Color(0xFF7C3AED)
            : AppConstants.posTextDark;

    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: border),
        ),
        child: Icon(icon, size: 16, color: fg),
      ),
    );
  }
}

/// Validates and extracts [SelectedModifierEntry] rows from a single product's
/// modifier-set quantity map `{ setId -> { modId -> qty } }`.
({bool valid, Map<int, String> errorsBySetId, List<SelectedModifierEntry> entries, double extrasTotal})
_validateProductSetsSelection({
  required List<ResolvedModifierSet> sets,
  required Map<int, Map<int, int>> qtyBySetAndMod,
  ProductModel? includedProduct,
}) {
  final errors = <int, String>{};
  final entries = <SelectedModifierEntry>[];
  var extras = 0.0;

  for (final s in sets) {
    final modMap = qtyBySetAndMod[s.id] ?? const <int, int>{};
    final totalQty = modMap.values.fold(0, (sum, q) => sum + q);

    if (totalQty < s.minSelection) {
      errors[s.id] =
          'Select at least ${s.minSelection} option(s) in "${s.name}".';
    } else if (totalQty > s.maxSelection) {
      errors[s.id] =
          'You can select at most ${s.maxSelection} option(s) in "${s.name}".';
    }

    for (final mod in s.modifiers) {
      final q = modMap[mod.id] ?? 0;
      if (q <= 0) continue;
      extras += mod.price * q;
      entries.add(
        SelectedModifierEntry(
          modifierSetId: s.id,
          modifierSetName: s.name,
          modifierId: mod.id,
          modifierName: mod.name,
          unitPrice: mod.price,
          quantity: q,
          includedProductId: includedProduct?.id,
          includedProductName: includedProduct?.name,
          includedProductPrice: includedProduct?.price,
        ),
      );
    }
  }

  return (
    valid: errors.isEmpty,
    errorsBySetId: errors,
    entries: entries,
    extrasTotal: (extras * 100).roundToDouble() / 100,
  );
}

/// Dialog for customizing a normal product using its linked Modifier Sets.
class ProductModifierSelectionDialog {
  ProductModifierSelectionDialog._();

  static Future<List<SelectedModifierEntry>?> show(
    BuildContext context, {
    required ProductModel product,
    required List<ResolvedModifierSet> modifierSets,
    required String Function(double) formatCurrency,
  }) {
    final qtyBySetAndMod = <int, Map<int, int>>{
      for (final s in modifierSets) s.id: <int, int>{},
    };
    var validationErrors = <int, String>{};
    var showErrors = false;

    return showDialog<List<SelectedModifierEntry>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setPopupState) {
          final current = _validateProductSetsSelection(
            sets: modifierSets,
            qtyBySetAndMod: qtyBySetAndMod,
          );
          final totalPrice =
              ((product.price + current.extrasTotal) * 100).roundToDouble() /
                  100;

          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            contentPadding: const EdgeInsets.all(22),
            title: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3E8FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.tune_rounded,
                    color: Color(0xFF8B5CF6),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Customize ${product.name}',
                        style: GoogleFonts.inter(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        'Base price: ${formatCurrency(product.price)}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 380),
                    child: SingleChildScrollView(
                      child: Column(
                        children: modifierSets.map((s) {
                          return _ModifierSetSection(
                            resolvedSet: s,
                            quantitiesByModifierId:
                                qtyBySetAndMod[s.id] ?? const {},
                            formatCurrency: formatCurrency,
                            validationError: showErrors
                                ? validationErrors[s.id]
                                : null,
                            onChanged: (nextMap) {
                              setPopupState(() {
                                qtyBySetAndMod[s.id] = nextMap;
                                if (showErrors) {
                                  validationErrors =
                                      _validateProductSetsSelection(
                                    sets: modifierSets,
                                    qtyBySetAndMod: qtyBySetAndMod,
                                  ).errorsBySetId;
                                }
                              });
                            },
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                  const Divider(height: 22, color: Color(0xFFE5E7EB)),
                  Row(
                    children: [
                      Text(
                        'Item Total:',
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const Spacer(),
                      Text(
                        formatCurrency(totalPrice),
                        style: GoogleFonts.inter(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posGreen,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(
                  'Cancel',
                  style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              ElevatedButton.icon(
                onPressed: () {
                  final check = _validateProductSetsSelection(
                    sets: modifierSets,
                    qtyBySetAndMod: qtyBySetAndMod,
                  );
                  if (!check.valid) {
                    setPopupState(() {
                      showErrors = true;
                      validationErrors = check.errorsBySetId;
                    });
                    return;
                  }
                  Navigator.pop(ctx, check.entries);
                },
                icon: const Icon(Icons.add_shopping_cart_rounded, size: 17),
                label: Text(
                  'Add to Cart',
                  style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 11,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Result returned by [ComboModifierSelectionDialog.show].
typedef ComboSelectionResult = ({
  List<SelectedComboItemConfig> configs,
  int quantity,
});

/// Dialog for Combo Products: displays all included items, and for any included
/// item that has active Modifier Sets, renders its Modifier Sets independently
/// with min/max selection validation and live pricing.
class ComboModifierSelectionDialog {
  ComboModifierSelectionDialog._();

  static Future<ComboSelectionResult?> show(
    BuildContext context, {
    required ProductModel comboProduct,
    required List<ResolvedModifierSet> Function(ProductModel item)
        resolveSetsForItem,
    required String Function(double) formatCurrency,
  }) {
    final comboItems = comboProduct.comboItems;
    final selectionsByIndex = <int, Map<int, Map<int, int>>>{};
    final setsByIndex = <int, List<ResolvedModifierSet>>{};

    for (var i = 0; i < comboItems.length; i++) {
      final sets = resolveSetsForItem(comboItems[i]);
      setsByIndex[i] = sets;
      selectionsByIndex[i] = {
        for (final s in sets) s.id: <int, int>{},
      };
    }

    final anyModifiersExist = setsByIndex.values.any((s) => s.isNotEmpty);
    var comboQuantity = 1;
    var errorsByIndex = <int, Map<int, String>>{};
    var showErrors = false;

    ({
      bool valid,
      double totalExtras,
      List<SelectedComboItemConfig> configs,
      Map<int, Map<int, String>> errs,
    }) evaluate() {
      var valid = true;
      var totalExtras = 0.0;
      final configs = <SelectedComboItemConfig>[];
      final errs = <int, Map<int, String>>{};

      for (var i = 0; i < comboItems.length; i++) {
        final ci = comboItems[i];
        final sets = setsByIndex[i] ?? const [];
        final qtyMap = selectionsByIndex[i] ?? const {};
        final res = _validateProductSetsSelection(
          sets: sets,
          qtyBySetAndMod: qtyMap,
          includedProduct: ci,
        );
        if (!res.valid) {
          valid = false;
          errs[i] = res.errorsBySetId;
        }
        totalExtras += res.extrasTotal;
        configs.add(
          SelectedComboItemConfig(
            includedProduct: ci,
            selectedModifiers: res.entries,
          ),
        );
      }

      return (
        valid: valid,
        totalExtras: (totalExtras * 100).roundToDouble() / 100,
        configs: configs,
        errs: errs,
      );
    }

    return showDialog<ComboSelectionResult>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setPopupState) {
          final current = evaluate();
          final totalUnitPrice =
              ((comboProduct.price + current.totalExtras) * 100)
                      .roundToDouble() /
                  100;
          final totalExtendedPrice =
              ((totalUnitPrice * comboQuantity) * 100).roundToDouble() / 100;

          return AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            contentPadding: const EdgeInsets.all(22),
            title: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.layers_rounded,
                    color: Color(0xFFD97706),
                    size: 22,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        comboProduct.name,
                        style: GoogleFonts.inter(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        anyModifiersExist
                            ? 'Combo Base: ${formatCurrency(comboProduct.price)} · Customize included items'
                            : 'Combo Package (${comboItems.length} items included)',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: anyModifiersExist ? 500 : 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 370),
                    child: comboItems.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Text(
                              'No sub-items configured for this combo.',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          )
                        : SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: List.generate(comboItems.length, (i) {
                                final item = comboItems[i];
                                final sets = setsByIndex[i] ?? const [];
                                final itemErrors = errorsByIndex[i] ?? const {};

                                return Container(
                                  margin: const EdgeInsets.only(bottom: 10),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: const Color(0xFFE5E7EB),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.chevron_right_rounded,
                                            size: 18,
                                            color: Color(0xFFD97706),
                                          ),
                                          const SizedBox(width: 4),
                                          Expanded(
                                            child: Text(
                                              item.name,
                                              style: GoogleFonts.inter(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w800,
                                                color: AppConstants.posTextDark,
                                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                            ),
                                          ),
                                          if (sets.isEmpty)
                                            Text(
                                              'Included',
                                              style: GoogleFonts.inter(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w600,
                                                color: const Color(0xFF16A34A),
                                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                            ),
                                        ],
                                      ),
                                      if (sets.isNotEmpty) ...[
                                        const SizedBox(height: 10),
                                        ...sets.map((s) {
                                          return _ModifierSetSection(
                                            resolvedSet: s,
                                            quantitiesByModifierId:
                                                selectionsByIndex[i]?[s.id] ??
                                                    const {},
                                            formatCurrency: formatCurrency,
                                            validationError: showErrors
                                                ? itemErrors[s.id]
                                                : null,
                                            onChanged: (nextMap) {
                                              setPopupState(() {
                                                selectionsByIndex[i] ??= {};
                                                selectionsByIndex[i]![s.id] =
                                                    nextMap;
                                                if (showErrors) {
                                                  errorsByIndex = evaluate().errs;
                                                }
                                              });
                                            },
                                          );
                                        }),
                                      ],
                                    ],
                                  ),
                                );
                              }),
                            ),
                          ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFBEB),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFDE68A)),
                    ),
                    child: Row(
                      children: [
                        Text(
                          'Combo Quantity',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF92400E),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const Spacer(),
                        _StepperBtn(
                          icon: Icons.remove,
                          enabled: comboQuantity > 1,
                          onTap: () => setPopupState(() => comboQuantity--),
                        ),
                        SizedBox(
                          width: 36,
                          child: Text(
                            '$comboQuantity',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFF92400E),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                        _StepperBtn(
                          icon: Icons.add,
                          enabled: true,
                          highlighted: true,
                          onTap: () => setPopupState(() => comboQuantity++),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 20, color: Color(0xFFE5E7EB)),
                  Row(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            comboQuantity > 1 ? 'Total ($comboQuantity combos):' : 'Combo Price:',
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          if (current.totalExtras > 0)
                            Text(
                              'Base ${formatCurrency(comboProduct.price)} + Extras ${formatCurrency(current.totalExtras)}',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        formatCurrency(totalExtendedPrice),
                        style: GoogleFonts.inter(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posGreen,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(
                  'Cancel',
                  style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              ElevatedButton.icon(
                onPressed: () {
                  final check = evaluate();
                  if (!check.valid) {
                    setPopupState(() {
                      showErrors = true;
                      errorsByIndex = check.errs;
                    });
                    return;
                  }
                  Navigator.pop(
                    ctx,
                    (configs: check.configs, quantity: comboQuantity),
                  );
                },
                icon: const Icon(Icons.add_shopping_cart_rounded, size: 17),
                label: Text(
                  'Add to Cart',
                  style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 11,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Shared cart-row customization display widget (Combo items + nested Modifiers,
/// or Normal product Modifier entries) used identically by Quick Sale and Dine-In.
class CartCustomizationLinesView extends StatelessWidget {
  final ProductModel product;
  final List<SelectedModifierEntry> modifierEntries;
  final List<SelectedComboItemConfig> comboSelections;
  final List<dynamic> legacyModifiers;
  final String Function(double) formatCurrency;

  const CartCustomizationLinesView({
    super.key,
    required this.product,
    required this.modifierEntries,
    required this.comboSelections,
    required this.legacyModifiers,
    required this.formatCurrency,
  });

  @override
  Widget build(BuildContext context) {
    final widgets = <Widget>[];

    if (product.isCombo &&
        (comboSelections.isNotEmpty || product.comboItems.isNotEmpty)) {
      if (comboSelections.isNotEmpty) {
        for (final ci in comboSelections) {
          widgets.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                '> ${ci.includedProduct.name}',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFFD97706),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          );
          for (final m in ci.selectedModifiers) {
            final qtyTxt = m.quantity > 1 ? ' x${m.quantity}' : '';
            final priceTxt = m.unitPrice > 0
                ? ' (+${formatCurrency(m.totalPerParentUnit)})'
                : '';
            widgets.add(
              Padding(
                padding: const EdgeInsets.only(left: 10, bottom: 2),
                child: Text(
                  '• ${m.modifierName}$qtyTxt$priceTxt',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            );
          }
        }
      } else {
        for (final c in product.comboItems) {
          widgets.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                '> ${c.name}',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFFD97706),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          );
        }
      }
    } else if (modifierEntries.isNotEmpty) {
      for (final m in modifierEntries) {
        final qtyTxt = m.quantity > 1 ? ' (x${m.quantity})' : '';
        final priceTxt = m.unitPrice > 0
            ? ' (+${formatCurrency(m.totalPerParentUnit)})'
            : '';
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              '• ${m.modifierName}$qtyTxt$priceTxt',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.black,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        );
      }
    } else if (legacyModifiers.isNotEmpty) {
      final counts = <String, int>{};
      final prices = <String, double>{};
      for (final m in legacyModifiers) {
        final name = (m as dynamic).name.toString();
        final price = ((m as dynamic).price as num).toDouble();
        counts[name] = (counts[name] ?? 0) + 1;
        prices[name] = price;
      }
      counts.forEach((name, count) {
        final p = prices[name] ?? 0.0;
        final priceTxt = p > 0 ? ' (+${formatCurrency(p * count)})' : '';
        final label = count > 1 ? '• $name (x$count)$priceTxt' : '• $name$priceTxt';
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.black,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        );
      });
    }

    if (widgets.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 4, left: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: widgets,
      ),
    );
  }
}
