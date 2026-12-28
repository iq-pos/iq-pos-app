import '../models/category_model.dart';
import '../models/modifier_model.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../services/location_service.dart';

// ══════════════════════════════════════════════════════
//  PRODUCT CACHE
//
//  The local half of the catalogue: what this device already knows about the
//  menu, held so that opening the till does not mean downloading it again.
//
//      Product API ──▶ Product Repository ──▶ ProductCache (SQLite)
//                                                  │
//                                                  ▼
//                                          Product ViewModel
//                                          /              \
//                                    Quick Sale         Dine-In
//
//  Everything here is keyed by business. One till can be signed into by two
//  different restaurants, and a menu is the last thing that may leak between
//  them — so every row carries the business it belongs to, every read is
//  filtered by it, and signing in as a different business drops the previous
//  one's rows outright. Signing in again as the *same* business keeps them,
//  which is the whole point: that login should open onto a menu, not a spinner.
//
//  An interface rather than a class because the storage under it is not the
//  same everywhere: a Windows till and an Android handheld both get SQLite
//  through different plugins, and a browser gets neither. Everything above
//  this line is written once against the interface, so the repository has no
//  idea which one it is talking to and no screen ever has to care.
// ══════════════════════════════════════════════════════

/// The lowercased haystack a product is searched by.
///
/// Name and SKU, which is exactly what the two ordering screens matched on
/// before the search moved in here — deliberately not widened to brand or
/// subtitle. A scan puts the scanned code into the same search box, and a
/// broader haystack could put a *different* product at the top of the grid
/// because its brand happened to contain those characters.
///
/// Built once when the catalogue is stored rather than per keystroke: with
/// 5,000 products, lowercasing two fields per product per character typed is
/// 10,000 string allocations a keystroke. The SQLite cache writes it into a
/// column and the ViewModel builds the same string for its in-memory index, so
/// a search matches identically whichever answers it.
String productSearchText(ProductModel product) {
  if (!product.hasVariations || product.variations.isEmpty) {
    return '${product.name} ${product.sku ?? ''}'.toLowerCase();
  }
  final varTokens = product.variations
      .map((v) => '${v.sku} ${v.barcode ?? ''} ${v.combinationLabel}')
      .join(' ');
  return '${product.name} ${product.sku ?? ''} $varTokens'.toLowerCase();
}

/// A catalogue read back out of local storage, for one business.
class CachedCatalog {
  final List<ProductModel> products;
  final List<CategoryModel> categories;
  final List<ModifierModel> modifiers;
  final List<ModifierSetModel> modifierSets;

  /// When the server was last successfully read, or null if it never has been.
  final DateTime? syncedAt;

  const CachedCatalog({
    this.products = const [],
    this.categories = const [],
    this.modifiers = const [],
    this.modifierSets = const [],
    this.syncedAt,
  });

  const CachedCatalog.empty() : this();

  /// Whether there is anything here worth showing.
  ///
  /// Products alone decide it. A catalogue with categories and no products is
  /// an empty menu, and opening Quick Sale onto one would look exactly like a
  /// restaurant that sells nothing.
  bool get isEmpty => products.isEmpty;
  bool get isNotEmpty => !isEmpty;
}

abstract class ProductCache {
  /// Prepares the store. Safe to call repeatedly; only the first does work.
  ///
  /// Never throws. A cache that cannot be opened — an unsupported platform, a
  /// read-only data directory, a corrupt file — leaves [isPersistent] false and
  /// the POS running against the server alone, which is what it did before this
  /// layer existed. Losing the cache must never cost the counter a shift.
  Future<void> open();

  /// Whether what is written here will still be here after a restart.
  ///
  /// False on web and after a failed [open]. Worth exposing because it changes
  /// what a cold start means: with it, products are on screen before the first
  /// request; without it, the first load is always a download.
  bool get isPersistent;

  /// Everything stored for one business & active location, in one read.
  ///
  /// When [allowOfflineFallback] is true and the exact `(businessId, locationId)`
  /// scope has zero rows (e.g. cold start before location context settled or
  /// legacy `location_id = 0` rows), safely falls back to `location_id = 0` or
  /// the single unambiguous stored location/business in local storage.
  Future<CachedCatalog> read(
    String businessId, {
    int? locationId,
    bool allowOfflineFallback = false,
  });

  /// The one product this business/location stores under a scanned code, or null.
  Future<ProductModel?> findByScanCode(
    String businessId,
    String code, {
    int? locationId,
    bool allowOfflineFallback = false,
  });

  /// Resolves a scanned SKU or barcode to both the parent product and (when
  /// a variation's SKU or barcode matched) the specific [ProductVariationModel].
  Future<ProductScanMatch?> findScanMatchByCode(
    String businessId,
    String code, {
    int? locationId,
    bool allowOfflineFallback = false,
  });

  /// Drops every row except those matching [businessId] and active [locationId].
  Future<bool> retainOnly(String businessId, {int? locationId});

  /// Replaces one business & location's stored catalogue wholesale.
  Future<void> replaceCatalog({
    required String businessId,
    int? locationId,
    required List<ProductModel> products,
    required List<CategoryModel> categories,
    required DateTime syncedAt,
    List<ModifierModel> modifiers = const [],
    List<ModifierSetModel> modifierSets = const [],
  });

  /// Stores/replaces modifiers and modifier sets along with their mapping tables.
  Future<void> replaceModifiers({
    required String businessId,
    int? locationId,
    required List<ModifierModel> modifiers,
    required List<ModifierSetModel> modifierSets,
  });

  /// Upserts individual modifiers from incremental delta sync.
  Future<void> upsertModifiers(
    String businessId,
    List<ModifierModel> modifiers, {
    int? locationId,
  });

  /// Drops deleted modifiers and unlinks them from modifier sets.
  Future<void> removeModifiers(
    String businessId,
    List<int> ids, {
    int? locationId,
  });

  /// Upserts modifier sets and atomically refreshes their product and modifier links.
  Future<void> upsertModifierSets(
    String businessId,
    List<ModifierSetModel> modifierSets, {
    int? locationId,
  });

  /// Drops deleted modifier sets and their mappings.
  Future<void> removeModifierSets(
    String businessId,
    List<int> ids, {
    int? locationId,
  });

  /// Writes only the products given, leaving the rest of the catalogue alone.
  Future<void> upsertProducts(
    String businessId,
    List<ProductModel> products, {
    int? locationId,
    DateTime? syncedAt,
  });

  /// Drops products by id.
  Future<void> removeProducts(
    String businessId,
    List<int> ids, {
    int? locationId,
  });

  /// Searches cached products for one business & location by name, SKU, or barcode.
  Future<List<ProductModel>> searchProducts(
    String businessId,
    String query, {
    int? locationId,
    int limit = 50,
  });

  /// Direct stock count and status update for one product or one variation.
  Future<void> updateStockDirect(
    String businessId,
    int productId,
    int? stock,
    String stockStatus, {
    int? locationId,
    bool? trackStock,
    int? variationId,
  });

  /// Applies signed quantity deltas against cached products (and variations) for offline sales.
  Future<void> adjustLocalStockDelta({
    required String businessId,
    int? locationId,
    required Map<int, int> qtyDeltaByProductId,
    Map<int, int> qtyDeltaByVariationId = const {},
  });

  /// Writes only the categories given, leaving products and other categories alone.
  Future<void> upsertCategories(
    String businessId,
    List<CategoryModel> categories, {
    int? locationId,
  });

  /// Drops categories by id.
  Future<void> removeCategories(
    String businessId,
    List<int> ids, {
    int? locationId,
  });

  /// Reads cached quantities from the centralized `stocks` store, keyed by
  /// `'<productId>:<variationId ?? 0>'`.
  Future<Map<String, int>> readStocks(
    String businessId, {
    int? locationId,
    bool allowOfflineFallback = false,
  });

  /// Authoritatively replaces the cached `stocks` rows for `(businessId, locationId)`.
  Future<void> replaceStocks(
    String businessId,
    Map<String, int> qtyByScopeKey, {
    int? locationId,
  });

  /// Upserts specific product/variation rows in the `stocks` store without
  /// touching product catalog rows or JSON payloads.
  Future<void> upsertStocks(
    String businessId,
    List<({int productId, int? variationId, int stock, String? updatedAt})> entries, {
    int? locationId,
  });

  /// Applies stock quantity deltas (positive = deduct) strictly to the `stocks` store.
  Future<void> adjustStocksDeltaOnly({
    required String businessId,
    required Map<String, int> deltaByScopeKey,
    int? locationId,
  });

  /// Empties the store, for every business and location.
  Future<void> clear();
}

/// The cache for platforms with no SQLite of their own, and the fallback for a
/// device whose database would not open.
///
/// It holds the catalogue for as long as the app is running, so navigating
/// between Quick Sale and Dine-In still costs nothing. What it cannot do is
/// survive a restart, which turns a cold start back into a download.
class InMemoryProductCache implements ProductCache {
  final Map<String, CachedCatalog> _byScope = {};
  final Map<String, Map<String, int>> _stocksByScope = {};

  static String _stockScopeKey(int productId, int? variationId) =>
      '$productId:${(variationId != null && variationId > 0) ? variationId : 0}';

  static int _effectiveLocationId(int? locationId) {
    if (locationId != null && locationId >= 0) return locationId;
    return LocationService.instance.currentLocationId ?? 0;
  }

  static String _scopeKey(String businessId, [int? locationId]) =>
      '${businessId.trim()}:${_effectiveLocationId(locationId)}';

  @override
  bool get isPersistent => false;

  @override
  Future<void> open() async {}

  String? _resolveFallbackScopeKey(String businessId, int requestedLocId) {
    final biz = businessId.trim();
    if (biz.isNotEmpty) {
      final zeroKey = '$biz:0';
      if (requestedLocId != 0 && (_byScope[zeroKey]?.isNotEmpty ?? false)) {
        return zeroKey;
      }
      final matches = _byScope.entries
          .where((e) => e.key.startsWith('$biz:') && e.value.isNotEmpty)
          .map((e) => e.key)
          .toList(growable: false);
      if (matches.length == 1) return matches.first;
      return null;
    }
    final nonEmpty = _byScope.entries
        .where((e) => e.value.isNotEmpty)
        .map((e) => e.key)
        .toList(growable: false);
    if (nonEmpty.length == 1) return nonEmpty.first;
    return null;
  }

  @override
  Future<CachedCatalog> read(
    String businessId, {
    int? locationId,
    bool allowOfflineFallback = false,
  }) async {
    final locId = _effectiveLocationId(locationId);
    final exactKey = _scopeKey(businessId, locId);
    final exact = _byScope[exactKey];
    if (exact != null && exact.isNotEmpty) return exact;
    if (allowOfflineFallback) {
      final fallbackKey = _resolveFallbackScopeKey(businessId, locId);
      if (fallbackKey != null) return _byScope[fallbackKey]!;
    }
    return exact ?? const CachedCatalog.empty();
  }

  @override
  Future<ProductModel?> findByScanCode(
    String businessId,
    String code, {
    int? locationId,
    bool allowOfflineFallback = false,
  }) async {
    final match = await findScanMatchByCode(
      businessId,
      code,
      locationId: locationId,
      allowOfflineFallback: allowOfflineFallback,
    );
    return match?.product;
  }

  @override
  Future<ProductScanMatch?> findScanMatchByCode(
    String businessId,
    String code, {
    int? locationId,
    bool allowOfflineFallback = false,
  }) async {
    final wanted = code.trim();
    if (wanted.isEmpty) return null;

    final products = (await read(
      businessId,
      locationId: locationId,
      allowOfflineFallback: allowOfflineFallback,
    ))
        .products;
    for (final product in products) {
      for (final v in product.variations) {
        if (_sameCode(v.sku, wanted)) {
          return ProductScanMatch(product: product, matchedVariation: v);
        }
      }
    }
    for (final product in products) {
      for (final v in product.variations) {
        if (_sameCode(v.barcode, wanted)) {
          return ProductScanMatch(product: product, matchedVariation: v);
        }
      }
    }
    for (final product in products) {
      if (_sameCode(product.sku, wanted)) {
        return ProductScanMatch(product: product);
      }
    }
    for (final product in products) {
      if (_sameCode(product.barcode, wanted)) {
        return ProductScanMatch(product: product);
      }
    }
    return null;
  }

  static bool _sameCode(String? stored, String wanted) {
    final value = stored?.trim();
    if (value == null || value.isEmpty) return false;
    return value.toLowerCase() == wanted.toLowerCase();
  }

  @override
  Future<bool> retainOnly(String businessId, {int? locationId}) async {
    final biz = businessId.trim();
    final explicitOrActiveLocId = (locationId != null && locationId >= 0)
        ? locationId
        : LocationService.instance.currentLocationId;
    final filterByLoc =
        explicitOrActiveLocId != null && explicitOrActiveLocId > 0;
    final before = _byScope.length;
    if (filterByLoc) {
      final key = _scopeKey(biz, explicitOrActiveLocId);
      _byScope.removeWhere((k, _) => k != key);
      _stocksByScope.removeWhere((k, _) => k != key);
    } else {
      final prefix = '$biz:';
      _byScope.removeWhere((k, _) => !k.startsWith(prefix));
      _stocksByScope.removeWhere((k, _) => !k.startsWith(prefix));
    }
    return _byScope.length < before;
  }

  @override
  Future<void> replaceCatalog({
    required String businessId,
    int? locationId,
    required List<ProductModel> products,
    required List<CategoryModel> categories,
    required DateTime syncedAt,
    List<ModifierModel> modifiers = const [],
    List<ModifierSetModel> modifierSets = const [],
  }) async {
    final key = _scopeKey(businessId, locationId);
    _byScope[key] = CachedCatalog(
      products: List<ProductModel>.unmodifiable(products),
      categories: List<CategoryModel>.unmodifiable(categories),
      modifiers: List<ModifierModel>.unmodifiable(modifiers),
      modifierSets: List<ModifierSetModel>.unmodifiable(modifierSets),
      syncedAt: syncedAt,
    );
    final seededStocks = <String, int>{};
    for (final p in products) {
      if (p.id <= 0) continue;
      if (p.stock != null) {
        seededStocks[_stockScopeKey(p.id, null)] = p.stock!;
      }
      for (final v in p.variations) {
        if (v.id > 0 && v.stock != null) {
          seededStocks[_stockScopeKey(p.id, v.id)] = v.stock!;
        }
      }
    }
    _stocksByScope[key] = seededStocks;
  }

  @override
  Future<void> replaceModifiers({
    required String businessId,
    int? locationId,
    required List<ModifierModel> modifiers,
    required List<ModifierSetModel> modifierSets,
  }) async {
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    _byScope[key] = CachedCatalog(
      products: current.products,
      categories: current.categories,
      modifiers: List<ModifierModel>.unmodifiable(modifiers),
      modifierSets: List<ModifierSetModel>.unmodifiable(modifierSets),
      syncedAt: current.syncedAt,
    );
  }

  @override
  Future<void> upsertModifiers(
    String businessId,
    List<ModifierModel> modifiers, {
    int? locationId,
  }) async {
    if (modifiers.isEmpty) return;
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    final byId = {for (final m in current.modifiers) m.id: m};
    for (final m in modifiers) {
      byId[m.id] = m;
    }
    _byScope[key] = CachedCatalog(
      products: current.products,
      categories: current.categories,
      modifiers: List<ModifierModel>.unmodifiable(byId.values),
      modifierSets: current.modifierSets,
      syncedAt: current.syncedAt,
    );
  }

  @override
  Future<void> removeModifiers(
    String businessId,
    List<int> ids, {
    int? locationId,
  }) async {
    if (ids.isEmpty) return;
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    final drop = ids.toSet();
    final nextMods = current.modifiers.where((m) => !drop.contains(m.id)).toList();
    final nextSets = current.modifierSets.map((ms) {
      final filteredMIds = ms.modifierIds.where((id) => !drop.contains(id)).toList();
      final filteredInline = ms.inlineModifiers.where((m) => !drop.contains(m.id)).toList();
      return ModifierSetModel(
        id: ms.id,
        businessId: ms.businessId,
        name: ms.name,
        minSelection: ms.minSelection,
        maxSelection: ms.maxSelection,
        status: ms.status,
        displayOrder: ms.displayOrder,
        productIds: ms.productIds,
        modifierIds: List<int>.unmodifiable(filteredMIds),
        inlineModifiers: List<ModifierModel>.unmodifiable(filteredInline),
        updatedAt: ms.updatedAt,
      );
    }).toList();
    _byScope[key] = CachedCatalog(
      products: current.products,
      categories: current.categories,
      modifiers: List<ModifierModel>.unmodifiable(nextMods),
      modifierSets: List<ModifierSetModel>.unmodifiable(nextSets),
      syncedAt: current.syncedAt,
    );
  }

  @override
  Future<void> upsertModifierSets(
    String businessId,
    List<ModifierSetModel> modifierSets, {
    int? locationId,
  }) async {
    if (modifierSets.isEmpty) return;
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    final byId = {for (final s in current.modifierSets) s.id: s};
    for (final s in modifierSets) {
      byId[s.id] = s;
    }
    _byScope[key] = CachedCatalog(
      products: current.products,
      categories: current.categories,
      modifiers: current.modifiers,
      modifierSets: List<ModifierSetModel>.unmodifiable(byId.values),
      syncedAt: current.syncedAt,
    );
  }

  @override
  Future<void> removeModifierSets(
    String businessId,
    List<int> ids, {
    int? locationId,
  }) async {
    if (ids.isEmpty) return;
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    final drop = ids.toSet();
    _byScope[key] = CachedCatalog(
      products: current.products,
      categories: current.categories,
      modifiers: current.modifiers,
      modifierSets: List<ModifierSetModel>.unmodifiable(
        current.modifierSets.where((s) => !drop.contains(s.id)),
      ),
      syncedAt: current.syncedAt,
    );
  }

  @override
  Future<void> upsertProducts(
    String businessId,
    List<ProductModel> products, {
    int? locationId,
    DateTime? syncedAt,
  }) async {
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    final byId = {for (final p in current.products) p.id: p};
    for (final p in products) {
      byId[p.id] = p;
    }
    _byScope[key] = CachedCatalog(
      products: List.unmodifiable(byId.values),
      categories: current.categories,
      modifiers: current.modifiers,
      modifierSets: current.modifierSets,
      syncedAt: syncedAt ?? current.syncedAt,
    );
  }

  @override
  Future<void> removeProducts(
    String businessId,
    List<int> ids, {
    int? locationId,
  }) async {
    if (ids.isEmpty) return;
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    final drop = ids.toSet();
    _byScope[key] = CachedCatalog(
      products: List.unmodifiable(
        current.products.where((p) => !drop.contains(p.id)),
      ),
      categories: current.categories,
      modifiers: current.modifiers,
      modifierSets: current.modifierSets,
      syncedAt: current.syncedAt,
    );
  }

  @override
  Future<List<ProductModel>> searchProducts(
    String businessId,
    String query, {
    int? locationId,
    int limit = 50,
  }) async {
    final wanted = query.trim().toLowerCase();
    if (wanted.isEmpty) return const [];

    final catalog = await read(businessId, locationId: locationId);
    final results = <ProductModel>[];
    for (final p in catalog.products) {
      final name = p.name.toLowerCase();
      final sku = p.sku?.toLowerCase() ?? '';
      final barcode = p.barcode?.toLowerCase() ?? '';
      final matchesVar = p.variations.any(
        (v) =>
            v.sku.toLowerCase().contains(wanted) ||
            (v.barcode?.toLowerCase() ?? '').contains(wanted) ||
            v.combinationLabel.toLowerCase().contains(wanted),
      );
      if (name.contains(wanted) || sku.contains(wanted) || barcode.contains(wanted) || matchesVar) {
        results.add(p);
        if (results.length >= limit) break;
      }
    }
    return results;
  }

  @override
  Future<void> updateStockDirect(
    String businessId,
    int productId,
    int? stock,
    String stockStatus, {
    int? locationId,
    bool? trackStock,
    int? variationId,
  }) async {
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    final list = List<ProductModel>.from(current.products);
    final idx = list.indexWhere((p) => p.id == productId);
    if (idx >= 0) {
      if (variationId != null && variationId > 0) {
        final vars = list[idx].variations.map((v) {
          if (v.id != variationId) return v;
          return v.copyWith(
            stock: stock,
            stockStatus: stockStatus,
            trackStock: trackStock ?? v.trackStock,
          );
        }).toList(growable: false);
        list[idx] = list[idx].copyWith(variations: vars);
      } else {
        list[idx] = list[idx].copyWith(
          stock: stock,
          stockStatus: stockStatus,
          trackStock: trackStock ?? list[idx].trackStock,
        );
      }
      _byScope[key] = CachedCatalog(
        products: List.unmodifiable(list),
        categories: current.categories,
        modifiers: current.modifiers,
        modifierSets: current.modifierSets,
        syncedAt: current.syncedAt,
      );
    }
  }

  @override
  Future<void> adjustLocalStockDelta({
    required String businessId,
    int? locationId,
    required Map<int, int> qtyDeltaByProductId,
    Map<int, int> qtyDeltaByVariationId = const {},
  }) async {
    if (qtyDeltaByProductId.isEmpty && qtyDeltaByVariationId.isEmpty) return;
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    final list = List<ProductModel>.from(current.products);
    var changed = false;
    for (var i = 0; i < list.length; i++) {
      var p = list[i];
      var itemChanged = false;
      final delta = qtyDeltaByProductId[p.id];
      if (delta != null && delta != 0 && p.trackStock) {
        final nextStock = ((p.stock ?? 0) - delta) < 0 ? 0 : ((p.stock ?? 0) - delta);
        final nextStatus = nextStock == 0
            ? 'OutOfStock'
            : (p.stockStatus == 'OutOfStock' ? 'InStock' : p.stockStatus);
        p = p.copyWith(stock: nextStock, stockStatus: nextStatus);
        itemChanged = true;
      }
      if (qtyDeltaByVariationId.isNotEmpty && p.variations.isNotEmpty) {
        var varsChanged = false;
        final nextVars = p.variations.map((v) {
          final vDelta = qtyDeltaByVariationId[v.id];
          if (vDelta == null || vDelta == 0 || !v.trackStock) return v;
          final nextStock = ((v.stock ?? 0) - vDelta) < 0 ? 0 : ((v.stock ?? 0) - vDelta);
          final nextStatus = nextStock == 0
              ? 'OutOfStock'
              : (v.stockStatus == 'OutOfStock' ? 'InStock' : v.stockStatus);
          varsChanged = true;
          return v.copyWith(stock: nextStock, stockStatus: nextStatus);
        }).toList(growable: false);
        if (varsChanged) {
          p = p.copyWith(variations: nextVars);
          itemChanged = true;
        }
      }
      if (itemChanged) {
        list[i] = p;
        changed = true;
      }
    }
    if (changed) {
      _byScope[key] = CachedCatalog(
        products: List.unmodifiable(list),
        categories: current.categories,
        modifiers: current.modifiers,
        modifierSets: current.modifierSets,
        syncedAt: current.syncedAt,
      );
    }
  }

  @override
  Future<void> upsertCategories(
    String businessId,
    List<CategoryModel> categories, {
    int? locationId,
  }) async {
    if (categories.isEmpty) return;
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    final byId = {for (final c in current.categories) c.id: c};
    for (final c in categories) {
      byId[c.id] = c;
    }
    _byScope[key] = CachedCatalog(
      products: current.products,
      categories: List.unmodifiable(byId.values),
      modifiers: current.modifiers,
      modifierSets: current.modifierSets,
      syncedAt: current.syncedAt,
    );
  }

  @override
  Future<void> removeCategories(
    String businessId,
    List<int> ids, {
    int? locationId,
  }) async {
    if (ids.isEmpty) return;
    final key = _scopeKey(businessId, locationId);
    final current = await read(businessId, locationId: locationId);
    final drop = ids.toSet();
    _byScope[key] = CachedCatalog(
      products: current.products,
      categories: List.unmodifiable(
        current.categories.where((c) => !drop.contains(c.id)),
      ),
      modifiers: current.modifiers,
      modifierSets: current.modifierSets,
      syncedAt: current.syncedAt,
    );
  }

  @override
  Future<Map<String, int>> readStocks(
    String businessId, {
    int? locationId,
    bool allowOfflineFallback = false,
  }) async {
    final locId = _effectiveLocationId(locationId);
    final exact = _stocksByScope[_scopeKey(businessId, locId)];
    if (exact != null && exact.isNotEmpty) return Map<String, int>.from(exact);
    if (allowOfflineFallback) {
      final fallbackKey = _resolveFallbackScopeKey(businessId, locId);
      if (fallbackKey != null) {
        final fb = _stocksByScope[fallbackKey];
        if (fb != null) return Map<String, int>.from(fb);
      }
    }
    return exact == null ? const {} : Map<String, int>.from(exact);
  }

  @override
  Future<void> replaceStocks(
    String businessId,
    Map<String, int> qtyByScopeKey, {
    int? locationId,
  }) async {
    _stocksByScope[_scopeKey(businessId, locationId)] =
        Map<String, int>.from(qtyByScopeKey);
  }

  @override
  Future<void> upsertStocks(
    String businessId,
    List<({int productId, int? variationId, int stock, String? updatedAt})> entries, {
    int? locationId,
  }) async {
    final map = _stocksByScope.putIfAbsent(
      _scopeKey(businessId, locationId),
      () => <String, int>{},
    );
    for (final e in entries) {
      if (e.productId <= 0) continue;
      map[_stockScopeKey(e.productId, e.variationId)] = e.stock;
    }
  }

  @override
  Future<void> adjustStocksDeltaOnly({
    required String businessId,
    required Map<String, int> deltaByScopeKey,
    int? locationId,
  }) async {
    if (deltaByScopeKey.isEmpty) return;
    final map = _stocksByScope.putIfAbsent(
      _scopeKey(businessId, locationId),
      () => <String, int>{},
    );
    for (final entry in deltaByScopeKey.entries) {
      if (entry.value == 0) continue;
      final cur = map[entry.key] ?? 0;
      map[entry.key] = (cur - entry.value).clamp(0, 9999999);
    }
  }

  @override
  Future<void> clear() async {
    _byScope.clear();
    _stocksByScope.clear();
  }
}
