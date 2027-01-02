import '../models/modifier_model.dart';
import '../models/product_model.dart';
import '../models/product_modifier_model.dart';
import '../models/product_variation_model.dart';

/// Canonical key identifying a product + its customization & unit price.
///
/// Legacy signature kept for existing modifier-product callers & tests.
String cartSignature(
  ProductModel product,
  List<ProductModifierModel> modifiers,
  double unitPrice, {
  int? variationId,
  String? notes,
}) {
  final names = modifiers.map((m) => m.name).toList()..sort();
  final cleanNote = notes?.trim() ?? '';
  final noteSuffix = cleanNote.isNotEmpty ? '|N:$cleanNote' : '';
  if (variationId != null && variationId > 0) {
    return '${product.id}|V$variationId|${names.join(',')}|${unitPrice.toStringAsFixed(2)}$noteSuffix';
  }
  return '${product.id}|${names.join(',')}|${unitPrice.toStringAsFixed(2)}$noteSuffix';
}

/// Extended cart signature supporting Product Variations, centralized Modifier Sets
/// (including duplicate modifier quantities), and per-included-item Combo selections.
String cartSignatureV2({
  required ProductModel product,
  required double unitPrice,
  int? variationId,
  List<ProductModifierModel> legacyModifiers = const [],
  List<SelectedModifierEntry> modifierEntries = const [],
  List<SelectedComboItemConfig> comboSelections = const [],
  String? notes,
}) {
  if (modifierEntries.isEmpty && comboSelections.isEmpty) {
    return cartSignature(
      product,
      legacyModifiers,
      unitPrice,
      variationId: variationId,
      notes: notes,
    );
  }

  final parts = <String>[
    if (variationId != null && variationId > 0) 'V$variationId',
  ];
  if (comboSelections.isNotEmpty) {
    for (var i = 0; i < comboSelections.length; i++) {
      final ci = comboSelections[i];
      final modParts = ci.selectedModifiers
          .map(
            (m) =>
                '${m.includedProductId ?? ci.includedProduct.id}:${m.modifierSetId ?? 0}:${m.modifierId ?? 0}:${m.modifierName}x${m.quantity}@${m.unitPrice.toStringAsFixed(2)}',
          )
          .toList()
        ..sort();
      parts.add('C$i:${ci.includedProduct.id}[${modParts.join(',')}]');
    }
  } else {
    final modParts = modifierEntries
        .map(
          (m) =>
              '${m.modifierSetId ?? 0}:${m.modifierId ?? 0}:${m.modifierName}x${m.quantity}@${m.unitPrice.toStringAsFixed(2)}',
        )
        .toList()
      ..sort();
    parts.add('M[${modParts.join(',')}]');
  }

  final cleanNote = notes?.trim() ?? '';
  final noteSuffix = cleanNote.isNotEmpty ? '|N:$cleanNote' : '';
  return '${product.id}|${parts.join(';')}|${unitPrice.toStringAsFixed(2)}$noteSuffix';
}

bool _sameIntList(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _sameModifierSets(List<ModifierSetModel> a, List<ModifierSetModel> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    final sa = a[i];
    final sb = b[i];
    if (sa.id != sb.id ||
        sa.name != sb.name ||
        sa.minSelection != sb.minSelection ||
        sa.maxSelection != sb.maxSelection ||
        sa.status != sb.status ||
        sa.displayOrder != sb.displayOrder ||
        !_sameIntList(sa.productIds, sb.productIds) ||
        !_sameIntList(sa.modifierIds, sb.modifierIds) ||
        sa.inlineModifiers.length != sb.inlineModifiers.length) {
      return false;
    }
    for (var j = 0; j < sa.inlineModifiers.length; j++) {
      final ma = sa.inlineModifiers[j];
      final mb = sb.inlineModifiers[j];
      if (ma.id != mb.id ||
          ma.name != mb.name ||
          ma.price != mb.price ||
          ma.status != mb.status) {
        return false;
      }
    }
  }
  return true;
}

/// Reconciles one cart item's product, modifier entries, and combo selections
/// against the freshly synchronized [allModifiers] / [allModifierSets] /
/// [productLookup] so modifier renames, price edits, deactivations, unlinks,
/// and deletions take effect immediately in Quick Sale & Dine-In carts.
({
  ProductModel product,
  ProductVariationModel? selectedVariation,
  List<SelectedModifierEntry> modifierEntries,
  List<SelectedComboItemConfig> comboSelections,
  double customPrice,
  bool changed,
}) reconcileCartItemWithCatalog({
  required ProductModel product,
  ProductVariationModel? selectedVariation,
  required List<SelectedModifierEntry> modifierEntries,
  required List<SelectedComboItemConfig> comboSelections,
  required List<ProductModifierModel> legacyModifiers,
  required double currentCustomPrice,
  required List<ModifierModel> allModifiers,
  required List<ModifierSetModel> allModifierSets,
  required ProductModel? Function(int id) productLookup,
  bool isPriceOverridden = false,
}) {
  final latestProd = productLookup(product.id);
  final nextProd = latestProd ?? product;
  final latestVar = selectedVariation != null
      ? nextProd.findVariationById(selectedVariation.id)
      : null;
  final nextVar = latestVar ?? selectedVariation;
  final baseBefore = selectedVariation?.price ?? product.price;
  final baseAfter = nextVar?.price ?? nextProd.price;
  final priceDelta = baseAfter - baseBefore;
  bool changed = (latestProd != null &&
          (latestProd.name != product.name ||
              latestProd.price != product.price ||
              !_sameModifierSets(
                latestProd.modifierSets,
                product.modifierSets,
              ))) ||
      (latestVar != null &&
          selectedVariation != null &&
          (latestVar.combinationLabel != selectedVariation.combinationLabel ||
              latestVar.price != selectedVariation.price ||
              latestVar.sku != selectedVariation.sku));

  final hasModifierCatalog =
      allModifiers.isNotEmpty || allModifierSets.isNotEmpty;
  final modsById = {for (final m in allModifiers) m.id: m};
  final setsById = {for (final s in allModifierSets) s.id: s};

  List<SelectedModifierEntry> reconcileEntries(
    List<SelectedModifierEntry> entries, {
    required int ownerProductId,
    required ProductModel? ownerProduct,
  }) {
    if (entries.isEmpty) return entries;
    final canVerifyDeletedLastSet = !hasModifierCatalog && ownerProduct != null;
    if (!hasModifierCatalog && !canVerifyDeletedLastSet) return entries;
    final out = <SelectedModifierEntry>[];
    for (final e in entries) {
      ModifierSetModel? matchedSet;
      if (e.modifierSetId != null && e.modifierSetId! > 0) {
        matchedSet = setsById[e.modifierSetId!];
        if (allModifierSets.isNotEmpty) {
          if (matchedSet == null ||
              !matchedSet.isActive ||
              !matchedSet.productIds.contains(ownerProductId)) {
            changed = true;
            continue;
          }
        } else if (ownerProduct != null &&
            !ownerProduct.modifierSets
                .any((s) => s.id == e.modifierSetId && s.isActive)) {
          changed = true;
          continue;
        }
      }
      if (e.modifierId != null && e.modifierId! > 0) {
        final matchedMod = modsById[e.modifierId!];
        if (allModifiers.isNotEmpty &&
            (matchedMod == null || !matchedMod.isActive)) {
          changed = true;
          continue;
        }
        if (matchedSet != null &&
            matchedSet.modifierIds.isNotEmpty &&
            !matchedSet.modifierIds.contains(e.modifierId!)) {
          changed = true;
          continue;
        }
        final nextName = matchedMod?.name ?? e.modifierName;
        final nextUnitPrice =
            isPriceOverridden ? e.unitPrice : (matchedMod?.price ?? e.unitPrice);
        final nextSetName = matchedSet?.name ?? e.modifierSetName;
        if (nextName != e.modifierName ||
            nextUnitPrice != e.unitPrice ||
            nextSetName != e.modifierSetName) {
          changed = true;
        }
        out.add(
          e.copyWith(
            modifierName: nextName,
            unitPrice: nextUnitPrice,
            modifierSetName: nextSetName,
          ),
        );
      } else {
        out.add(e);
      }
    }
    return out;
  }

  final nextEntries = reconcileEntries(
    modifierEntries,
    ownerProductId: nextProd.id,
    ownerProduct: latestProd,
  );
  final nextCombos = comboSelections.map((ci) {
    final latestInc = productLookup(ci.includedProduct.id);
    final nextInc = latestInc ?? ci.includedProduct;
    if (latestInc != null &&
        (latestInc.name != ci.includedProduct.name ||
            !_sameModifierSets(
              latestInc.modifierSets,
              ci.includedProduct.modifierSets,
            ))) {
      changed = true;
    }
    final nextNestedMods = reconcileEntries(
      ci.selectedModifiers,
      ownerProductId: nextInc.id,
      ownerProduct: latestInc,
    );
    return SelectedComboItemConfig(
      includedProduct: nextInc,
      selectedModifiers: nextNestedMods,
    );
  }).toList(growable: false);

  double nextCustomPrice = currentCustomPrice;
  if (!isPriceOverridden) {
    if (modifierEntries.isNotEmpty || nextEntries.isNotEmpty) {
      nextCustomPrice = baseAfter +
          nextEntries.fold<double>(0.0, (s, m) => s + m.totalPerParentUnit);
    } else if (comboSelections.isNotEmpty || nextCombos.isNotEmpty) {
      nextCustomPrice = baseAfter +
          nextCombos.fold<double>(0.0, (s, c) => s + c.modifiersTotal);
    } else if (priceDelta != 0) {
      nextCustomPrice = currentCustomPrice + priceDelta;
    }
  }

  if (nextCustomPrice != currentCustomPrice) {
    changed = true;
  }

  return (
    product: nextProd,
    selectedVariation: nextVar,
    modifierEntries: nextEntries,
    comboSelections: nextCombos,
    customPrice: nextCustomPrice,
    changed: changed,
  );
}

/// Validates a cart line's active Modifier Set rules after sync. Returns an
/// actionable error message if a required minimum or maximum constraint is
/// violated by the current selections, otherwise null.
String? validateCartItemModifiersAfterSync({
  required ProductModel product,
  required List<SelectedModifierEntry> modifierEntries,
  required List<SelectedComboItemConfig> comboSelections,
  required List<ResolvedModifierSet> Function(ProductModel product) getSetsForProduct,
}) {
  String? checkSets(
    String itemName,
    List<ResolvedModifierSet> sets,
    List<SelectedModifierEntry> selected,
  ) {
    for (final resolved in sets) {
      final count = selected
          .where((e) => e.modifierSetId == resolved.id)
          .fold<int>(0, (s, e) => s + e.quantity);
      if (count < resolved.minSelection) {
        return 'Please select at least ${resolved.minSelection} option(s) for "${resolved.name}" on $itemName.';
      }
      if (count > resolved.maxSelection) {
        return 'Selection limit (${resolved.maxSelection}) exceeded for "${resolved.name}" on $itemName.';
      }
    }
    return null;
  }

  if (product.isCombo && comboSelections.isNotEmpty) {
    for (final ci in comboSelections) {
      final err = checkSets(
        ci.includedProduct.name,
        getSetsForProduct(ci.includedProduct),
        ci.selectedModifiers,
      );
      if (err != null) return err;
    }
    return null;
  }

  return checkSets(product.name, getSetsForProduct(product), modifierEntries);
}
