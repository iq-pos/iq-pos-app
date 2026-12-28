import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/category_model.dart';
import '../models/modifier_model.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../services/app_mode_controller.dart';
import '../services/category_service.dart';
import '../services/image_sync_service.dart';
import '../services/location_service.dart';
import '../services/product_service.dart';
import '../services/terminal_service.dart';
import 'product_cache.dart';
import 'product_cache_unsupported.dart'
    if (dart.library.io) 'product_cache_sqlite.dart';

// ══════════════════════════════════════════════════════
//  PRODUCT REPOSITORY
//
//  The only thing in the app that knows the catalogue has two sources.
//
//      ┌──────────────┐        ┌──────────────────┐
//      │  Product API │        │ Local Product DB │
//      └──────┬───────┘        └────────┬─────────┘
//             └────────────┬────────────┘
//                          ▼
//                  ProductRepository
//                          ▼
//                  Product ViewModel
//
//  Screens ask the ViewModel; the ViewModel asks this. Nothing above this line
//  decides when to hit the network, which is the whole point — that decision
//  used to live in `initState` on two different screens, which is why walking
//  from Quick Sale to Dine-In and back cost four downloads of the same menu.
// ══════════════════════════════════════════════════════

/// What a sync attempt produced.
///
/// A failure carries no products at all rather than an empty list, because the
/// two mean opposite things: "the shop sells nothing" would wipe a working till,
/// "the server did not answer" must leave it exactly as it was.
class SyncResult {
  final bool success;
  final String? message;
  final List<ProductModel> products;
  final List<CategoryModel> categories;
  final List<ModifierModel> modifiers;
  final List<ModifierSetModel> modifierSets;
  final DateTime? syncedAt;

  const SyncResult._({
    required this.success,
    this.message,
    this.products = const [],
    this.categories = const [],
    this.modifiers = const [],
    this.modifierSets = const [],
    this.syncedAt,
  });

  const SyncResult.success({
    required List<ProductModel> products,
    required List<CategoryModel> categories,
    required DateTime syncedAt,
    List<ModifierModel> modifiers = const [],
    List<ModifierSetModel> modifierSets = const [],
  }) : this._(
         success: true,
         products: products,
         categories: categories,
         modifiers: modifiers,
         modifierSets: modifierSets,
         syncedAt: syncedAt,
       );

  const SyncResult.failure(String message)
    : this._(success: false, message: message);
}

class ProductRepository {
  ProductRepository._();
  static final ProductRepository instance = ProductRepository._();

  /// Overridable so tests can run against a cache that is not a real file.
  @visibleForTesting
  ProductCache cache = createProductCache();

  /// Products per request while paging the catalogue down.
  ///
  /// 500 rather than the API's default 40: 5,000 products is 10 requests at
  /// this size and 125 at that one, and the response is small enough that the
  /// larger page is the cheaper of the two by a wide margin.
  static const int _pageSize = 500;

  /// Stops a malformed `totalPages` turning a sync into an endless loop.
  /// 200 pages is 100,000 products — far past anything this POS is sold into.
  static const int _maxPages = 200;

  /// Always false: every product refresh performs a complete synchronization
  /// (full API fetch + clear old local images & SQLite cache + write latest)
  /// so added, updated, and deleted products stay 100% consistent.
  static const bool deltaSyncEnabled = false;

  /// How long any one SQLite cache operation may take before it is abandoned.
  ///
  /// The cache is an optimisation, and an optimisation is never allowed to be
  /// the reason a till will not open. If local storage cannot answer inside
  /// this — a locked file, a data directory that is not there, a platform whose
  /// plugin never replies — the POS carries on as though the cache were empty
  /// and goes to the server, which is exactly what it did before this existed.
  ///
  /// Note: image downloads are NOT bounded by this short SQLite budget, because
  /// downloading dozens or hundreds of product images over mobile/Wi-Fi uses
  /// its own per-image timeout inside [ImageSyncService].
  static const Duration _cacheBudget = Duration(seconds: 20);

  // ── Local ───────────────────────────────────────────────────

  /// Reads what this device already has for one business. No network, ever.
  ///
  /// This is what a cold start shows first: the catalogue that was on disk when
  /// the app last closed, on screen before any request has been made.
  ///
  /// Any other business's rows (and cached images) are dropped on the way past.
  /// Signing back in as the same business skips all of it and reads.
  Future<CachedCatalog> loadFromCache(String businessId) async {
    try {
      await ImageSyncService.instance.initialize();
    } catch (error) {
      debugPrint('Image dir init skipped during cache read: $error');
    }

    final read = await _guard(() async {
      await cache.open();
      final isOffline = AppModeController.instance.isOfflineMode;
      final activeLocId = businessId.trim().isNotEmpty
          ? (LocationService.instance.currentLocationId ??
              TerminalService.instance.current?.locationId ??
              (await LocationService.instance.loadSavedLocation(
                businessId: businessId,
              ))?.id)
          : (LocationService.instance.currentLocationId ??
              TerminalService.instance.current?.locationId);
      // Never purge cached SQLite products or images when reopening in Offline Mode.
      if (businessId.trim().isNotEmpty && !isOffline) {
        final droppedOtherBusiness = await cache.retainOnly(
          businessId,
          locationId: activeLocId,
        );
        if (droppedOtherBusiness) {
          await ImageSyncService.instance.clearAllImages();
        }
      }
      return cache.read(
        businessId,
        locationId: activeLocId,
        allowOfflineFallback: isOffline,
      );
    }, 'read');
    return read ?? const CachedCatalog.empty();
  }

  /// Resolves a scanned code against what this device already has. No network.
  ///
  /// The first step of every scan: a till that has synced its catalogue holds
  /// the answer already, and going to the server for it would put a round trip
  /// — and, on a counter whose connection has dropped, a six-second timeout —
  /// between the item leaving the cashier's hand and reaching the bag.
  ///
  /// Null covers both "this business has no such code" and "the cache could not
  /// answer". Neither is a verdict: the caller falls through to the API, which
  /// is the only thing allowed to say a product does not exist.
  Future<ProductModel?> findCachedByScanCode(String businessId, String code) =>
      _guard<ProductModel?>(
        () => cache.findByScanCode(
          businessId,
          code,
          allowOfflineFallback: AppModeController.instance.isOfflineMode,
        ),
        'scan lookup',
      );

  Future<ProductScanMatch?> findCachedScanMatchByCode(String businessId, String code) =>
      _guard<ProductScanMatch?>(
        () => cache.findScanMatchByCode(
          businessId,
          code,
          allowOfflineFallback: AppModeController.instance.isOfflineMode,
        ),
        'variation scan lookup',
      );

  /// Searches products stored locally in SQLite cache by query matching name, SKU, or barcode.
  ///
  /// No network or API calls, ever.
  Future<List<ProductModel>> searchCachedProducts(
    String businessId,
    String query, {
    int limit = 50,
  }) async {
    final results = await _guard<List<ProductModel>>(
      () => cache.searchProducts(businessId, query, limit: limit),
      'search products',
    );
    return results ?? const [];
  }

  /// Whether the catalogue will survive a restart on this device.
  bool get isCachePersistent => cache.isPersistent;

  /// Ensures local cache & images match `(businessId, locationId)`, purging stale rows if switched.
  Future<void> retainLocationContext(
    String businessId, {
    int? locationId,
  }) async {
    if (businessId.trim().isEmpty) return;
    final dropped = await _guard(() async {
      await cache.open();
      return cache.retainOnly(businessId, locationId: locationId);
    }, 'retain location');
    if (dropped == true) {
      try {
        await ImageSyncService.instance.clearAllImages();
      } catch (e) {
        debugPrint('Image cache clear on location switch failed: $e');
      }
    }
  }

  /// Forgets every business's stored catalogue and deletes all cached local
  /// product images.
  Future<void> clearCache() async {
    await _guard(cache.clear, 'clear');
    try {
      await ImageSyncService.instance.clearAllImages();
    } catch (error) {
      debugPrint('Image cache clear failed: $error');
    }
  }

  // ── Local writes ────────────────────────────────────────────
  //
  // The write-through path. An Inventory edit already has the row the server
  // confirmed, so the cache is corrected from it directly while keeping local
  // product image storage consistent (deleting old images when updated/removed).

  Future<ProductModel> saveProduct(
    String businessId,
    ProductModel product, {
    String? previousLocalPath,
    String? previousImageUrl,
    bool syncImage = true,
  }) async {
    var enriched = product;
    if (syncImage) {
      try {
        enriched = await ImageSyncService.instance.syncSingleProductImage(
          product,
          previousLocalPath: previousLocalPath,
          previousImageUrl: previousImageUrl,
        );
      } catch (error) {
        debugPrint('Single product image sync failed: $error');
      }
    }
    await _guard(() => cache.upsertProducts(businessId, [enriched]), 'save product');
    return enriched;
  }

  Future<void> saveProducts(String businessId, List<ProductModel> products) =>
      _guard(() => cache.upsertProducts(businessId, products), 'save products');

  Future<void> deleteProduct(
    String businessId,
    int id, {
    String? localImagePath,
  }) async {
    await _guard(() => cache.removeProducts(businessId, [id]), 'delete product');
    try {
      await ImageSyncService.instance.deleteLocalImage(
        id,
        extraPath: localImagePath,
      );
    } catch (error) {
      debugPrint('Delete product local image failed: $error');
    }
  }

  Future<void> saveCategory(String businessId, CategoryModel category) => _guard(
    () => cache.upsertCategories(businessId, [category]),
    'save category',
  );

  /// Drops a category and rewrites the products that pointed at it.
  ///
  /// The server's `products.category_id` is `ON DELETE SET NULL`, so those
  /// products still exist and are still sellable — they simply have no category
  /// any more. Applying the same rule here keeps the till agreeing with the
  /// server without a full re-sync, and stops the category tabs offering a
  /// filter that would match nothing.
  Future<void> deleteCategory(
    String businessId,
    int id,
    List<ProductModel> orphaned,
  ) => _guard(() async {
    await cache.removeCategories(businessId, [id]);
    if (orphaned.isNotEmpty) {
      await cache.upsertProducts(businessId, orphaned);
    }
  }, 'delete category');

  Future<void> saveModifier(String businessId, ModifierModel modifier) =>
      _guard(() => cache.upsertModifiers(businessId, [modifier]), 'save modifier');

  Future<void> removeModifier(String businessId, int id) =>
      _guard(() => cache.removeModifiers(businessId, [id]), 'delete modifier');

  Future<void> saveModifierSet(String businessId, ModifierSetModel modifierSet) =>
      _guard(
        () => cache.upsertModifierSets(businessId, [modifierSet]),
        'save modifier set',
      );

  Future<void> removeModifierSet(String businessId, int id) => _guard(
    () => cache.removeModifierSets(businessId, [id]),
    'delete modifier set',
  );

  /// Runs one cache operation under [_cacheBudget], returning null if it could
  /// not be completed.
  ///
  /// Nothing above here treats a null as an error worth showing anybody: a
  /// cache that did not answer is a slower start, not a broken POS.
  Future<T?> _guard<T>(Future<T> Function() operation, String label) async {
    try {
      return await operation().timeout(_cacheBudget);
    } on TimeoutException {
      debugPrint('Product cache $label timed out; continuing without it.');
      return null;
    } catch (error) {
      debugPrint('Product cache $label failed: $error');
      return null;
    }
  }

  // ── Server ──────────────────────────────────────────────────

  /// Pulls the complete latest catalogue from the server, replaces all cached
  /// product images in local storage, and replaces the SQLite catalogue.
  ///
  /// Every refresh performs a complete synchronization (never an incremental
  /// update) so newly added, updated, and deleted products — along with their
  /// local images — stay completely consistent with the Admin Panel.
  ///
  /// Existing SQLite rows and images are cleared and replaced ONLY after the
  /// server responds cleanly with both categories and products, so an offline
  /// or failed refresh never wipes a working till.
  Future<SyncResult> sync({required String businessId, DateTime? since}) async {
    final categoryFuture = CategoryService.instance.getCategories(
      all: true,
    );
    final modifierBundleFuture =
        ProductService.instance.getModifierSyncBundle(businessId: businessId);

    final categoryResult = await categoryFuture;
    if (categoryResult['success'] != true) {
      return SyncResult.failure(
        categoryResult['message']?.toString() ?? 'Could not load categories.',
      );
    }
    final categories =
        (categoryResult['categories'] as List<CategoryModel>?) ??
        const <CategoryModel>[];

    // Always fetch the complete product list from the API (no updated_since).
    final download = await _downloadProducts(businessId: businessId);
    if (download.error != null) return SyncResult.failure(download.error!);

    final modifierBundle = await modifierBundleFuture;
    final modifiers = modifierBundle?.modifiers ?? const <ModifierModel>[];
    final modifierSets = modifierBundle?.modifierSets ?? const <ModifierSetModel>[];

    // Deduplicate by product id (preserving latest entry) so malformed
    // pagination can never create duplicate SQLite rows or duplicate images.
    final uniqueById = <int, ProductModel>{};
    for (final product in download.products) {
      uniqueById[product.id] = product;
    }
    final uniqueProducts = uniqueById.values.toList(growable: false);

    final syncedAt = DateTime.now();

    // Complete image synchronization:
    List<ProductModel> enriched;
    try {
      enriched = await ImageSyncService.instance.replaceAllImages(uniqueProducts);
    } catch (error) {
      debugPrint('Product image sync failed: $error');
      enriched = uniqueProducts;
    }

    // Complete SQLite synchronization:
    final wrote = await _guard(() async {
      await cache.replaceCatalog(
        businessId: businessId,
        products: enriched,
        categories: categories,
        modifiers: modifiers,
        modifierSets: modifierSets,
        syncedAt: syncedAt,
      );
      return true;
    }, 'write');

    // Confirm synchronization to the backend ONLY after both API downloads AND SQLite succeed.
    if (wrote == true) {
      await ProductService.instance.acknowledgeSync(businessId: businessId);
    }

    return SyncResult.success(
      products: enriched,
      categories: categories,
      modifiers: modifiers,
      modifierSets: modifierSets,
      syncedAt: syncedAt,
    );
  }

  /// Incremental delta synchronization for an already-seeded terminal.
  ///
  /// Fetches ONLY newly added, modified, and deleted products pending for this
  /// terminal (`GET /api/products/sync-delta?terminal_id=<id>`), downloads or
  /// removes ONLY the corresponding changed/deleted product images in Android
  /// storage, applies only the upserts/deletes to SQLite, and acknowledges ONLY
  /// the synced product IDs for this terminal once SQLite succeeds.
  ///
  /// Automatically falls back to full [sync] if the local SQLite cache is empty
  /// or if the backend endpoint is unavailable (404).
  Future<SyncResult> syncDelta({required String businessId}) async {
    final existing = await loadFromCache(businessId);
    if (existing.isEmpty) {
      return sync(businessId: businessId);
    }

    final delta = await ProductService.instance.fetchSyncDelta(businessId: businessId);
    if (delta.unsupported) {
      return sync(businessId: businessId);
    }
    if (!delta.success) {
      return SyncResult.failure(
        delta.error ?? 'Could not synchronize product updates.',
      );
    }

    final syncedAt = DateTime.now();

    // Nothing changed for this terminal — zero SQLite writes, zero image downloads.
    if (!delta.hasChanges) {
      return SyncResult.success(
        products: existing.products,
        categories: existing.categories,
        modifiers: existing.modifiers,
        modifierSets: existing.modifierSets,
        syncedAt: syncedAt,
      );
    }

    // Deduplicate upserted products by id.
    final uniqueUpsertsById = <int, ProductModel>{};
    for (final product in delta.upsertedProducts) {
      uniqueUpsertsById[product.id] = product;
    }
    final uniqueUpserts = uniqueUpsertsById.values.toList(growable: false);

    final existingById = {for (final p in existing.products) p.id: p};

    // Sync ONLY images for added/updated/deleted products (unchanged product
    // images are never re-downloaded or touched).
    List<ProductModel> enrichedUpserts;
    try {
      enrichedUpserts = await ImageSyncService.instance.syncDeltaImages(
        upsertedProducts: uniqueUpserts,
        deletedProductIds: delta.deletedProductIds,
        existingById: existingById,
      );
    } catch (error) {
      debugPrint('Delta product image sync failed: $error');
      enrichedUpserts = uniqueUpserts;
    }

    // Apply ONLY upserts and deletes into local SQLite, then read back the
    // consistent catalogue.
    final merged = await _guard<CachedCatalog>(() async {
      if (enrichedUpserts.isNotEmpty) {
        await cache.upsertProducts(
          businessId,
          enrichedUpserts,
          syncedAt: syncedAt,
        );
      }
      if (delta.deletedProductIds.isNotEmpty) {
        await cache.removeProducts(businessId, delta.deletedProductIds);
      }
      if (delta.categories.isNotEmpty) {
        await cache.upsertCategories(businessId, delta.categories);
      }
      if (delta.upsertedModifiers.isNotEmpty) {
        await cache.upsertModifiers(businessId, delta.upsertedModifiers);
      }
      if (delta.deletedModifierIds.isNotEmpty) {
        await cache.removeModifiers(businessId, delta.deletedModifierIds);
      }
      if (delta.upsertedModifierSets.isNotEmpty) {
        await cache.upsertModifierSets(businessId, delta.upsertedModifierSets);
      }
      if (delta.deletedModifierSetIds.isNotEmpty) {
        await cache.removeModifierSets(businessId, delta.deletedModifierSetIds);
      }
      return cache.read(businessId);
    }, 'delta write');

    if (merged == null) {
      return const SyncResult.failure(
        'Could not update local product database. Please try again.',
      );
    }

    // Confirm ONLY the synced entity IDs (at or before server snapshot time)
    // for THIS terminal once SQLite update has succeeded.
    await ProductService.instance.acknowledgeSync(
      productIds: delta.syncedProductIds,
      modifierIds: delta.syncedModifierIds,
      modifierSetIds: delta.syncedModifierSetIds,
      syncedBefore: delta.serverTime,
      businessId: businessId,
    );

    return SyncResult.success(
      products: merged.products,
      categories: merged.categories.isNotEmpty
          ? merged.categories
          : (delta.categories.isNotEmpty ? delta.categories : existing.categories),
      modifiers: merged.modifiers,
      modifierSets: merged.modifierSets,
      syncedAt: syncedAt,
    );
  }

  /// Direct update of stock quantities in local cache without a full network sync.
  Future<void> updateStockDirect(
    String businessId,
    int productId,
    int? stock,
    String stockStatus, {
    bool? trackStock,
    int? variationId,
  }) async {
    await _guard(
      () => cache.updateStockDirect(
        businessId,
        productId,
        stock,
        stockStatus,
        trackStock: trackStock,
        variationId: variationId,
      ),
      'updateStockDirect',
    );
  }

  /// Adjusts cached stock quantities locally by relative deltas (`deductQty > 0`)
  /// during offline order creation/updates.
  Future<void> adjustLocalStockDelta(
    String businessId,
    Map<int, int> qtyDeltaByProductId, {
    Map<int, int> qtyDeltaByVariationId = const {},
  }) async {
    if (qtyDeltaByProductId.isEmpty && qtyDeltaByVariationId.isEmpty) return;
    await _guard(
      () => cache.adjustLocalStockDelta(
        businessId: businessId,
        qtyDeltaByProductId: qtyDeltaByProductId,
        qtyDeltaByVariationId: qtyDeltaByVariationId,
      ),
      'adjustLocalStockDelta',
    );
  }

  /// Reads centralized stock quantities strictly from the local SQLite `stocks` table.
  Future<Map<String, int>> readStocks(
    String businessId, {
    int? locationId,
  }) async {
    final result = await _guard<Map<String, int>>(
      () => cache.readStocks(
        businessId,
        locationId: locationId,
        allowOfflineFallback: AppModeController.instance.isOfflineMode,
      ),
      'readStocks',
    );
    return result ?? const {};
  }

  /// Authoritatively replaces the local SQLite `stocks` entries for
  /// `(businessId, locationId)`.
  Future<void> replaceStocks(
    String businessId,
    Map<String, int> qtyByScopeKey, {
    int? locationId,
  }) async {
    await _guard(
      () => cache.replaceStocks(
        businessId,
        qtyByScopeKey,
        locationId: locationId,
      ),
      'replaceStocks',
    );
  }

  /// Upserts `stocks` rows strictly in SQLite `stocks` table without mutating
  /// `products` or `product_variations`.
  Future<void> upsertStocks(
    String businessId,
    List<({int productId, int? variationId, int stock, String? updatedAt})> entries, {
    int? locationId,
  }) async {
    if (entries.isEmpty) return;
    await _guard(
      () => cache.upsertStocks(
        businessId,
        entries,
        locationId: locationId,
      ),
      'upsertStocks',
    );
  }

  /// Applies stock deltas strictly to the local SQLite `stocks` table.
  Future<void> adjustStocksDeltaOnly({
    required String businessId,
    required Map<String, int> deltaByScopeKey,
    int? locationId,
  }) async {
    if (deltaByScopeKey.isEmpty) return;
    await _guard(
      () => cache.adjustStocksDeltaOnly(
        businessId: businessId,
        deltaByScopeKey: deltaByScopeKey,
        locationId: locationId,
      ),
      'adjustStocksDeltaOnly',
    );
  }

  /// Pages the product list down in full.
  ///
  /// The screens used to ask for `limit: 100` and take whatever came back,
  /// which quietly meant a 5,000-product shop had 4,900 items that could not be
  /// found in Quick Sale at all. Paging to the end is what makes the local
  /// catalogue the complete one.
  Future<_Download> _downloadProducts({String? businessId, DateTime? updatedSince}) async {
    final products = <ProductModel>[];

    for (var page = 1; page <= _maxPages; page++) {
      final result = await ProductService.instance.getProducts(
        page: page,
        limit: _pageSize,
        updatedSince: updatedSince,
        businessId: businessId,
      );

      if (result['success'] != true) {
        return _Download.failed(
          result['message']?.toString() ?? 'Could not load products.',
        );
      }

      products.addAll(
        (result['products'] as List<ProductModel>?) ?? const <ProductModel>[],
      );

      final pagination = result['pagination'];
      final totalPages = pagination is Map
          ? (int.tryParse('${pagination['totalPages']}') ?? 1)
          : 1;
      if (page >= totalPages) break;
    }

    return _Download.ok(products);
  }
}

class _Download {
  final List<ProductModel> products;
  final String? error;

  const _Download.ok(this.products) : error = null;
  const _Download.failed(this.error) : products = const [];
}
