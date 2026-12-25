/// Pure proportional price allocation shared by Quick Sale, Dine-In,
/// and the Update Price dialog breakdown preview.
///
/// Mirrors `allocateProportionalItemPrice` in
/// `iq-pos-backend/utils/modifierHelper.js` so frontend, receipts, SQLite,
/// and MySQL always agree to the exact paisa.
double roundMoney2(double value) {
  if (!value.isFinite) return 0.0;
  final scaled =
      ((value + (value >= 0 ? 1e-9 : -1e-9)) * 100.0).roundToDouble() / 100.0;
  return scaled == 0.0 ? 0.0 : scaled;
}

class ProportionalModInput {
  final String name;
  final double originalUnitPrice;
  final int quantity;

  const ProportionalModInput({
    required this.name,
    required this.originalUnitPrice,
    this.quantity = 1,
  });

  double get originalTotalPerParentUnit =>
      roundMoney2((originalUnitPrice < 0 ? 0.0 : originalUnitPrice) * (quantity < 1 ? 1 : quantity));
}

class ProportionalPriceResult {
  final double basePrice;
  final List<double> modifierUnitPrices;
  final double modifiersTotal;
  final double unitTotal;
  final double ratio;

  const ProportionalPriceResult({
    required this.basePrice,
    required this.modifierUnitPrices,
    required this.modifiersTotal,
    required this.unitTotal,
    required this.ratio,
  });
}

/// Distributes [targetUnitPrice] proportionally across [originalBasePrice] and
/// every modifier in [originalModifiers], adjusting any 1-paisa rounding
/// remainder so `basePrice + sum(modifierUnitPrice * qty) == targetUnitPrice`.
ProportionalPriceResult allocateProportionalItemPrice({
  required double originalBasePrice,
  required List<ProportionalModInput> originalModifiers,
  required double targetUnitPrice,
}) {
  final base0 = originalBasePrice > 0 && originalBasePrice.isFinite
      ? roundMoney2(originalBasePrice)
      : 0.0;
  final target = targetUnitPrice > 0 && targetUnitPrice.isFinite
      ? roundMoney2(targetUnitPrice)
      : 0.0;
  final safeQtys = originalModifiers
      .map((m) => m.quantity < 1 ? 1 : m.quantity)
      .toList(growable: false);
  final safeUnit0 = originalModifiers
      .map((m) => m.originalUnitPrice > 0 && m.originalUnitPrice.isFinite
          ? roundMoney2(m.originalUnitPrice)
          : 0.0)
      .toList(growable: false);

  if (target <= 0.0) {
    return ProportionalPriceResult(
      basePrice: 0.0,
      modifierUnitPrices: List<double>.filled(originalModifiers.length, 0.0),
      modifiersTotal: 0.0,
      unitTotal: 0.0,
      ratio: 0.0,
    );
  }

  double modsSum0 = 0.0;
  for (var i = 0; i < originalModifiers.length; i++) {
    modsSum0 = roundMoney2(modsSum0 + roundMoney2(safeUnit0[i] * safeQtys[i]));
  }
  final total0 = roundMoney2(base0 + modsSum0);

  if (total0 <= 0.0) {
    return ProportionalPriceResult(
      basePrice: target,
      modifierUnitPrices: List<double>.filled(originalModifiers.length, 0.0),
      modifiersTotal: 0.0,
      unitTotal: target,
      ratio: 0.0,
    );
  }

  final ratio = target / total0;
  var base1 = roundMoney2(base0 * ratio);
  final modUnits1 = <double>[
    for (var i = 0; i < originalModifiers.length; i++)
      roundMoney2(safeUnit0[i] * ratio),
  ];

  double computeModsSum(List<double> units) {
    var sum = 0.0;
    for (var i = 0; i < units.length; i++) {
      sum = roundMoney2(sum + roundMoney2(units[i] * safeQtys[i]));
    }
    return sum;
  }

  var modsSum1 = computeModsSum(modUnits1);
  final diff = roundMoney2(target - roundMoney2(base1 + modsSum1));

  if (diff.abs() >= 0.005) {
    if (base0 > 0.0 && roundMoney2(base1 + diff) >= 0.0) {
      base1 = roundMoney2(base1 + diff);
    } else {
      // Base is 0 (or would go negative): absorb remainder into largest qty==1 modifier.
      var bestIdx = -1;
      var bestAmount = -1.0;
      for (var i = 0; i < modUnits1.length; i++) {
        if (safeQtys[i] != 1) continue;
        final candidate = roundMoney2(modUnits1[i] + diff);
        if (candidate < 0.0) continue;
        if (modUnits1[i] > bestAmount) {
          bestAmount = modUnits1[i];
          bestIdx = i;
        }
      }
      if (bestIdx >= 0) {
        modUnits1[bestIdx] = roundMoney2(modUnits1[bestIdx] + diff);
        modsSum1 = computeModsSum(modUnits1);
      } else if (roundMoney2(base1 + diff) >= 0.0) {
        base1 = roundMoney2(base1 + diff);
      }
    }
  }

  final finalTotal = roundMoney2(base1 + modsSum1);
  return ProportionalPriceResult(
    basePrice: base1,
    modifierUnitPrices: modUnits1,
    modifiersTotal: modsSum1,
    unitTotal: finalTotal,
    ratio: ratio,
  );
}
