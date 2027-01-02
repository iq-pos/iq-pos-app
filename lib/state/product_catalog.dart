import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../data/business_details_sqlite.dart';
import '../data/product_cache.dart';
import '../data/product_repository.dart';
import '../data/user_sqlite.dart';
import 'stock_store.dart';
import '../models/category_model.dart';
import '../models/modifier_model.dart';
import '../models/product_model.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/business_module_service.dart';
import '../services/image_sync_service.dart';
import '../services/product_lookup_service.dart';
import '../services/product_service.dart';
import '../services/terminal_service.dart';
import '../utils/api_error_helper.dart';
import '../utils/serving_schedule_helper.dart';

// ══════════════════════════════════════════════════════
//  PRODUCT CATALOGUE  —  the shared product state
//
//                    Quick Sale ──┐
//                                 ├──▶ ProductCatalog ──▶ ProductRepository
//                    Dine-In ─────┘         │                     │
//                                           │              Local Product DB
//                                    notifyListeners
//
//  One catalogue for the whole POS, loaded once. Both ordering screens read
//  from it and neither talks to the product API, which is what makes walking
//  Quick Sale → Dine-In → Quick Sale cost nothing: the data is already here,
//  and a screen mounting is not an event that fetches anything.
//
//  The split with the database underneath is deliberate. The database is where
//  the catalogue *lives* — it survives the app closing. This is what the app is
//  *using* — the products currently on screen, and the notification that they
//  changed. Neither can do the other's job.
// ══════════════════════════════════════════════════════

/// The pseudo-category meaning "no category filter".
///
/// A filter value, not a category anyone created. Re-exported by
/// `widgets/category_selector.dart`, so the tabs, the popup and the ViewModel
/// are all comparing against one string rather than three copies of 'All'.
const String kAllCategories = 'All';

enum ProductCatalogStatus {
  /// Nothing has asked for it yet.
  idle,

  /// A first load is in flight — the cache read, or the download that follows
  /// when the cache turns out to be empty.
  loading,

  /// There are products to show. Not the same as "fresh": a catalogue read off
  /// disk at start-up is ready before the server has been spoken to at all.
  ready,
}

class ProductCatalog extends ChangeNotifier {
  ProductCatalog._();
  static final ProductCatalog instance = ProductCatalog._();

  /// Overridable for tests.
  @visibleForTesting
  ProductRepository repository = ProductRepository.instance;

  /// How the catalogue learns which restaurant it belongs to.
  ///
  /// Overridable so a test can name a business without standing up a signed-in
  /// session. An empty string is a valid key — it is what a device that has not
  /// signed in yet caches under, and it keeps that state from colliding with
  /// any real business.
  @visibleForTesting
  Future<String> Function() resolveBusinessId = () async {
    try {
      final user = await AuthService.instance.getStoredUser();
      final userBiz = user?.businessId.trim() ?? '';
      if (userBiz.isNotEmpty) return userBiz;
    } catch (_) {}
    try {
      final active = await UserSqlite.instance.getActiveUser();
      final activeBiz = active?.user.businessId.trim() ?? '';
      if (activeBiz.isNotEmpty) return activeBiz;
    } catch (_) {}
    final termBiz = TerminalService.instance.current?.businessId.trim() ?? '';
    if (termBiz.isNotEmpty) return termBiz;
    final moduleBiz =
        BusinessModuleService.instance.currentConfig.businessId.trim();
    if (moduleBiz.isNotEmpty) return moduleBiz;
    try {
      final latest =
          await BusinessDetailsSqlite.instance.getLatestBusinessDetails();
      final latestBiz = latest?.businessId.trim() ?? '';
      if (latestBiz.isNotEmpty) return latestBiz;
    } catch (_) {}
    return '';
  };

  /// Clock source for evaluating time-based serving schedule windows.
  @visibleForTesting
  DateTime Function() clock = () => DateTime.now();

  // ── State ───────────────────────────────────────────────────

  /// The business whose catalogue is currently loaded.
  String _businessId = '';

  List<ProductModel> _products = const [];
  List<ProductModel> _menu = const [];
  List<CategoryModel> _categories = const [];
  List<ModifierModel> _modifiers = const [];
  List<ModifierSetModel> _modifierSets = const [];
  Map<int, ModifierModel> _modifiersById = const {};
  Map<int, List<ResolvedModifierSet>> _modifierSetsByProductId = const {};
  bool _hasModifierCatalogData = false;
  Map<String, int> _categoryCounts = const {};
  Map<int, ProductModel> _byId = const {};
  bool _hasScheduledProducts = false;

  /// Lowercased search text per entry of [_menu], in the same order. See
  /// [productSearchText].
  List<String> _haystacks = const [];

  String? _menuEvalKey;
  List<ProductModel> _evaluatedMenu = const [];
  List<String> _evaluatedHaystacks = const [];
  Map<String, int> _evaluatedCounts = const {};

  ProductCatalogStatus _status = ProductCatalogStatus.idle;
  bool _isRefreshing = false;
  String? _lastError;
  DateTime? _lastSyncedAt;

  /// Set when something outside changed the catalogue — a product edited in
  /// Inventory, say. The next screen to ask for the catalogue re-syncs in the
  /// background instead of serving an answer already known to be out of date.
  bool _isStale = false;
  bool get isStale => _isStale;

  /// The in-flight first load, so two screens mounting at once share one.
  Future<void>? _initialLoad;
  bool _insideInitialLoad = false;

  /// A stored catalogue being erased in the background. See [clear].
  Future<void>? _pendingWipe;

  // ── Reads ───────────────────────────────────────────────────

  /// Everything cached, Inactive products included.
  List<ProductModel> get products => _products;

  /// What the ordering screens sell from — Active products filtered by their
  /// configured serving schedule and ordered by `serving_sequence`.
  ///
  /// Inactive ones are off the menu entirely: they are discontinued, not
  /// temporarily unavailable. Out-of-stock products stay in here when within
  /// their schedule and are greyed out by the grid.
  List<ProductModel> get menuProducts => _resolveAvailableMenu().menu;

  List<CategoryModel> get categories => _categories;

  /// Menu-product count per category name, plus `'All'`, reflecting items
  /// eligible under the current serving schedule.
  Map<String, int> get categoryCounts => _resolveAvailableMenu().counts;

  ProductCatalogStatus get status => _status;

  /// Whether there is nothing to draw yet.
  ///
  /// The distinction the ordering screens need: this is the only state that
  /// earns a spinner. A refresh over an existing catalogue is *not* one — the
  /// products stay on screen while it runs.
  bool get isInitialLoading =>
      _status != ProductCatalogStatus.ready && _products.isEmpty;

  /// Whether a sync is running. Drives the header button's disabled and
  /// "Refreshing…" state.
  bool get isRefreshing => _isRefreshing;

  /// Why the last sync failed, if it did. Cleared by the next success.
  String? get lastError => _lastError;

  /// When the server was last read successfully — restored from the cache on a
  /// cold start. Null means never, on this device.
  DateTime? get lastSyncedAt => _lastSyncedAt;

  ProductModel? productById(int id) => _byId[id];
  ProductModel? findById(int id) => _byId[id];

  List<ModifierModel> get modifiers => _modifiers;
  List<ModifierSetModel> get modifierSets => _modifierSets;

  /// Active ordered Modifier Sets + their active Modifiers for [product].
  /// Reads first from locally synchronized `modifiers` + `modifier_sets` tables,
  /// and falls back to `product.modifierSets` when only standalone `ProductModel`
  /// payloads exist (e.g. unit tests).
  List<ResolvedModifierSet> getModifierSetsForProduct(ProductModel product) {
    if (_hasModifierCatalogData) {
      return _modifierSetsByProductId[product.id] ?? const [];
    }
    final fromMap = _modifierSetsByProductId[product.id];
    if (fromMap != null && fromMap.isNotEmpty) {
      return fromMap;
    }
    if (product.modifierSets.isEmpty) return const [];
    return product.modifierSets
        .where((s) => s.isActive)
        .map((s) {
          final activeMods = s.inlineModifiers.where((m) => m.isActive).toList();
          return ResolvedModifierSet(modifierSet: s, modifiers: activeMods);
        })
        .where((r) => r.modifiers.isNotEmpty)
        .toList(growable: false);
  }

  /// True when tapping [product] requires opening a customization dialog.
  bool hasCustomizationsForProduct(ProductModel product) {
    if (product.isCombo) return true;
    if (getModifierSetsForProduct(product).isNotEmpty) return true;
    return product.isModifier && product.modifiers.isNotEmpty;
  }

  /// The business whose catalogue is loaded. Empty before the first load.
  String get businessId => _businessId;

  // ── Loading ─────────────────────────────────────────────────

  /// Makes sure there is a catalogue for the signed-in business, without
  /// insisting it is a fresh one.
  ///
  /// Called by every screen that shows products, on every mount. What it does
  /// on the second and later calls is the point of this whole file: nothing.
  ///
  ///     already loaded ──▶ return, no request
  ///     cache has rows ──▶ publish them, no request
  ///     cache is empty ──▶ publish empty local catalog, no request
  Future<void> ensureLoaded() {
    if (_status == ProductCatalogStatus.ready) {
      // If an earlier cold-start read in Offline Mode came back empty (e.g.,
      // before auth/location settled or after a transient cache error), retry
      // local SQLite instead of latching an empty menu for the whole session.
      if (_products.isEmpty &&
          AppModeController.instance.isOfflineMode &&
          _initialLoad == null) {
        return _initialLoad ??= _load(quietRetry: true);
      }
      return Future.value();
    }

    return _initialLoad ??= _load();
  }

  Future<void> _load({bool quietRetry = false}) async {
    _insideInitialLoad = true;
    if (!quietRetry) {
      _status = ProductCatalogStatus.loading;
      notifyListeners();
    }

    try {
      // A sign-out may still be erasing the previous business's catalogue. Wait
      // it out rather than racing it, or this load could read rows that are
      // about to be — or have half been — deleted.
      await _pendingWipe;

      _businessId = await resolveBusinessId();

      // Same business as last time → what is on disk is theirs, and this reads
      // it. A different one → `loadFromCache` has already dropped the previous
      // restaurant's rows on the way past, so this comes back empty and the
      // sync below fetches the new business's menu instead.
      final cached = await repository.loadFromCache(_businessId);

      if (cached.isNotEmpty) {
        // Reconcile existing cached products with Android local storage files
        // so images are immediately available offline with zero API calls.
        final products = cached.products;
        final reconciled = <ProductModel>[];
        final toUpdateInDb = <ProductModel>[];

        for (final product in products) {
          var effectivePath = product.localImagePath;
          final remoteUrl = product.imageUrl ?? product.resolvedImageUrl;

          if (effectivePath == null || effectivePath.isEmpty || !File(effectivePath).existsSync()) {
            final diskPath = ImageSyncService.getCachedLocalPath(product.id, remoteUrl);
            if (diskPath != null && diskPath.isNotEmpty && File(diskPath).existsSync()) {
              effectivePath = diskPath;
              final fixed = product.copyWith(localImagePath: effectivePath);
              reconciled.add(fixed);
              toUpdateInDb.add(fixed);
              continue;
            }
          }
          reconciled.add(effectivePath != product.localImagePath
              ? product.copyWith(localImagePath: effectivePath)
              : product);
        }

        if (toUpdateInDb.isNotEmpty) {
          unawaited(repository.saveProducts(_businessId, toUpdateInDb));
        }

        // The restart case: on screen from disk, with no request made and none
        // waited for. Refreshing from here is the cashier's decision, not a
        // cost the POS imposes on every launch.
        _publish(
          products: reconciled,
          categories: cached.categories,
          modifiers: cached.modifiers,
          modifierSets: cached.modifierSets,
          syncedAt: cached.syncedAt,
        );
        _status = ProductCatalogStatus.ready;
        _isStale = false;
        notifyListeners();
        return;
      }

      // Nothing stored yet — remain ready with empty local catalog rather than
      // triggering automatic Product / Image API calls on login or terminal entry.
      // Operators sync manually via the header Refresh button.
      _publish(
        products: const <ProductModel>[],
        categories: const <CategoryModel>[],
        modifiers: const <ModifierModel>[],
        modifierSets: const <ModifierSetModel>[],
        syncedAt: null,
      );
      _status = ProductCatalogStatus.ready;
      _isStale = false;
      notifyListeners();
    } finally {
      _insideInitialLoad = false;
      _initialLoad = null;
    }
  }

  /// Synchronizes the catalogue from the server.
  ///
  /// When the device already holds a cached catalogue and a POS terminal is
  /// active (and [forceFull] is false), performs an optimized incremental delta
  /// sync (`GET /api/products/sync-delta`) that fetches and updates ONLY added,
  /// modified, and deleted products + their images.
  ///
  /// Falls back to a full sync when [forceFull] is true, when the local cache
  /// is empty, or when no terminal is selected.
  ///
  /// Returns false immediately if a sync is already running.
  Future<bool> refresh({bool forceFull = false}) async {
    if (_isRefreshing) return false;
    return _sync(forceFull: forceFull);
  }

  /// Explicit alias for incremental delta synchronization (used by the
  /// "Update Product" button when pending updates are detected).
  Future<bool> syncPendingUpdates() => refresh(forceFull: false);

  /// Synchronizes ONLY a single updated product and its image from the Admin Panel,
  /// preserving all other locally stored products and SQLite data.
  Future<bool> syncUpdatedProduct(int productId) => syncUpdatedProducts([productId]);

  /// Synchronizes ONLY the specified updated product(s) and their images from the
  /// Admin Panel without triggering a complete product catalogue sync,
  /// preserving existing locally stored products and SQLite data.
  ///
  /// When [modifierIds], [modifierSetIds], or [syncModifiersToo] indicate
  /// pending Modifier or Modifier Set changes, performs incremental delta sync
  /// (`GET /api/products/sync-delta` + `/api/products/sync-ack`) so affected
  /// modifiers, modifier sets, and only linked products update cleanly without
  /// touching unrelated products.
  Future<bool> syncUpdatedProducts(
    List<int>? productIds, {
    List<int>? modifierIds,
    List<int>? modifierSetIds,
    bool syncModifiersToo = false,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      _lastError = 'Product synchronization is unavailable in Offline Mode.';
      notifyListeners();
      return false;
    }
    _businessId = await resolveBusinessId();
    final bizId = _businessId;

    final hasModifierOrSetUpdates = syncModifiersToo ||
        (modifierIds != null && modifierIds.isNotEmpty) ||
        (modifierSetIds != null && modifierSetIds.isNotEmpty);

    if (!hasModifierOrSetUpdates &&
        productIds != null &&
        productIds.isNotEmpty) {
      try {
        final List<ProductModel> updatedProducts = [];
        for (final id in productIds) {
          final prod = await ProductService.instance.getProduct(id, businessId: bizId);
          if (prod != null) {
            updatedProducts.add(prod);
          }
        }

        if (updatedProducts.isNotEmpty) {
          // Sync images ONLY for these updated products into local storage
          final existingById = {for (final p in _products) p.id: p};
          List<ProductModel> enriched = updatedProducts;
          try {
            enriched = await ImageSyncService.instance.syncDeltaImages(
              upsertedProducts: updatedProducts,
              deletedProductIds: const [],
              existingById: existingById,
            );
          } catch (e) {
            debugPrint('Image sync error for updated products: $e');
          }

          // Upsert ONLY these updated products into local SQLite
          await repository.saveProducts(bizId, enriched);

          // Reload from SQLite cache to preserve all other products
          final cached = await repository.loadFromCache(bizId);
          final baseProducts = cached.isNotEmpty ? cached.products : _products;
          final baseCategories =
              cached.isNotEmpty ? cached.categories : _categories;
          final baseModifiers =
              cached.isNotEmpty ? cached.modifiers : _modifiers;
          final baseModifierSets =
              cached.isNotEmpty ? cached.modifierSets : _modifierSets;

          final reconciled = _reconcileModifierSetsFromProducts(
            products: enriched,
            baseModifiers: baseModifiers,
            baseModifierSets: baseModifierSets,
            unlinkMissingForProducts: true,
          );
          for (final m in reconciled.touchedModifiers) {
            await repository.saveModifier(bizId, m);
          }
          for (final ms in reconciled.touchedSets) {
            await repository.saveModifierSet(bizId, ms);
          }

          if (baseProducts.isNotEmpty) {
            _publish(
              products: baseProducts,
              categories: baseCategories,
              modifiers: reconciled.modifiers,
              modifierSets: reconciled.modifierSets,
              syncedAt: DateTime.now(),
              modifierCatalogAuthoritative: true,
            );
          }

          // Acknowledge sync on backend for these product IDs
          await ProductService.instance.acknowledgeSync(
            productIds: productIds,
            businessId: bizId,
          );

          ProductLookupService.instance.clearCache();
          notifyListeners();
          return true;
        }
      } catch (e) {
        debugPrint('syncUpdatedProducts failed: $e');
      }
    }

    // Fallback to incremental delta sync (which also syncs only changed products and images)
    return syncPendingUpdates();
  }

  ({
    List<ModifierModel> modifiers,
    List<ModifierSetModel> modifierSets,
    List<ModifierModel> touchedModifiers,
    List<ModifierSetModel> touchedSets,
  }) _reconcileModifierSetsFromProducts({
    required List<ProductModel> products,
    required List<ModifierModel> baseModifiers,
    required List<ModifierSetModel> baseModifierSets,
    bool unlinkMissingForProducts = false,
  }) {
    final modsById = <int, ModifierModel>{for (final m in baseModifiers) m.id: m};
    final setsById = <int, ModifierSetModel>{
      for (final s in baseModifierSets) s.id: s,
    };
    final touchedMods = <int, ModifierModel>{};
    final touchedSets = <int, ModifierSetModel>{};

    for (final product in products) {
      final incomingSetIds = <int>{};
      for (final incomingSet in product.modifierSets) {
        if (incomingSet.id <= 0) continue;
        incomingSetIds.add(incomingSet.id);

        for (final inlineMod in incomingSet.inlineModifiers) {
          if (inlineMod.id > 0) {
            modsById[inlineMod.id] = inlineMod;
            touchedMods[inlineMod.id] = inlineMod;
          }
        }

        final prev = setsById[incomingSet.id];
        final mergedProductIds = <int>{
          ...?prev?.productIds,
          ...incomingSet.productIds,
          if (product.id > 0) product.id,
        }.toList(growable: false);

        final mergedModifierIds = incomingSet.modifierIds.isNotEmpty
            ? incomingSet.modifierIds
            : (incomingSet.inlineModifiers.isNotEmpty
                ? incomingSet.inlineModifiers
                    .where((m) => m.id > 0)
                    .map((m) => m.id)
                    .toList(growable: false)
                : (prev?.modifierIds ?? const <int>[]));

        final mergedInlineMods = incomingSet.inlineModifiers.isNotEmpty
            ? incomingSet.inlineModifiers
            : (prev?.inlineModifiers ?? const <ModifierModel>[]);

        final updatedSet = ModifierSetModel(
          id: incomingSet.id,
          businessId: incomingSet.businessId ?? prev?.businessId,
          name: incomingSet.name.isNotEmpty
              ? incomingSet.name
              : (prev?.name ?? ''),
          minSelection: incomingSet.minSelection,
          maxSelection: incomingSet.maxSelection,
          status: incomingSet.status,
          displayOrder: incomingSet.displayOrder,
          productIds: List<int>.unmodifiable(mergedProductIds),
          modifierIds: List<int>.unmodifiable(mergedModifierIds),
          inlineModifiers: List<ModifierModel>.unmodifiable(mergedInlineMods),
          updatedAt: incomingSet.updatedAt ?? prev?.updatedAt,
        );
        setsById[updatedSet.id] = updatedSet;
        touchedSets[updatedSet.id] = updatedSet;
      }

      if (unlinkMissingForProducts && product.id > 0) {
        for (final existing in setsById.values.toList(growable: false)) {
          if (!existing.productIds.contains(product.id) ||
              incomingSetIds.contains(existing.id)) {
            continue;
          }
          final nextProductIds = existing.productIds
              .where((id) => id != product.id)
              .toList(growable: false);
          final unlinked = ModifierSetModel(
            id: existing.id,
            businessId: existing.businessId,
            name: existing.name,
            minSelection: existing.minSelection,
            maxSelection: existing.maxSelection,
            status: existing.status,
            displayOrder: existing.displayOrder,
            productIds: List<int>.unmodifiable(nextProductIds),
            modifierIds: existing.modifierIds,
            inlineModifiers: existing.inlineModifiers,
            updatedAt: existing.updatedAt,
          );
          setsById[unlinked.id] = unlinked;
          touchedSets[unlinked.id] = unlinked;
        }
      }
    }

    return (
      modifiers: modsById.values.toList(growable: false),
      modifierSets: setsById.values.toList(growable: false),
      touchedModifiers: touchedMods.values.toList(growable: false),
      touchedSets: touchedSets.values.toList(growable: false),
    );
  }

  Future<bool> _sync({bool forceFull = false}) async {
    if (AppModeController.instance.isOfflineMode) {
      _lastError = 'Product synchronization is unavailable in Offline Mode.';
      _status = ProductCatalogStatus.ready;
      notifyListeners();
      return false;
    }
    _isRefreshing = true;
    _lastError = null;
    notifyListeners();

    try {
      // Await initial SQLite cache load if currently running externally to avoid racing
      if (_initialLoad != null && !_insideInitialLoad) {
        await _initialLoad;
      }

      // Resolved every time rather than trusted from the last load: Refresh can
      // be pressed on a device that has since been signed into by someone else,
      // and the catalogue it fetches must be stored under whoever is signed in
      // *now*.
      _businessId = await resolveBusinessId();

      final hasTerminal = (TerminalService.instance.current?.id ?? 0) > 0;
      final cached = _products.isNotEmpty
          ? null
          : await repository.loadFromCache(_businessId);
      final hasStoredProducts =
          _products.isNotEmpty || (cached?.isNotEmpty == true);
      final useIncremental = !forceFull && hasTerminal && hasStoredProducts;

      final result = useIncremental
          ? await repository.syncDelta(businessId: _businessId)
          : await repository.sync(businessId: _businessId);

      if (!result.success) {
        // Everything already loaded stays exactly where it is. A till that
        // blanked its menu because the network dropped would be unusable at the
        // precise moment that is hardest to fix.
        _lastError = ApiErrorHelper.sanitizeFailureMessage(result.message);

        // Ready even when there is nothing to show. The attempt is over, and a
        // screen left on its spinner would be waiting for something that is
        // never coming — the failed *first* load on a device with an empty
        // cache is exactly that case. An empty grid carrying [lastError] is the
        // honest answer, and it is one a cashier can act on.
        _status = ProductCatalogStatus.ready;
        return false;
      }

      _publish(
        products: result.products,
        categories: result.categories,
        modifiers: result.modifiers,
        modifierSets: result.modifierSets,
        syncedAt: result.syncedAt,
        modifierCatalogAuthoritative: true,
      );
      _lastError = null;
      _status = ProductCatalogStatus.ready;
      _isStale = false;

      // Scans are answered from a per-session cache of their own. A price, or a
      // barcode moved to another product, has to invalidate it — otherwise the
      // till keeps ringing up the copy taken before this sync.
      ProductLookupService.instance.clearCache();
      return true;
    } finally {
      _isRefreshing = false;
      notifyListeners();
    }
  }

  /// Marks the catalogue known-out-of-date without fetching anything.
  ///
  /// The fallback for an edit whose result the server did not hand back. The
  /// change is picked up the next time an ordering screen opens, rather than by
  /// re-downloading the whole catalogue the instant someone changes one price.
  void markStale() {
    _isStale = true;
  }

  // ── Write-through: one product or category at a time ────────
  //
  //      Inventory / Category screen
  //              ↓
  //          Product API          ← the server is still the authority
  //              ↓
  //      ProductCatalog.upsert…   ← SQLite and shared state, from its answer
  //              ↓
  //      Quick Sale + Dine-In     ← updated without a request between them
  //
  // Applied from the row the server returned, never from what was typed into
  // the form. A rejected or adjusted write then leaves the till showing what
  // was actually stored rather than what someone hoped to store.

  /// Adds or replaces one product, everywhere, keeping its local image file
  /// in Android storage synchronized (downloading new images and deleting old
  /// ones when the image is updated or cleared).
  Future<void> saveProduct(
    ProductModel product, {
    bool authoritativeModifierSets = false,
  }) async {
    final previous = _byId[product.id];
    final prevUrl = previous?.imageUrl ?? previous?.resolvedImageUrl;
    final nextUrl = product.imageUrl ?? product.resolvedImageUrl;
    final prevKey = ImageSyncService.canonicalImageKey(prevUrl);
    final nextKey = ImageSyncService.canonicalImageKey(nextUrl);
    final urlUnchanged = prevKey == nextKey;

    // Resolve an already-cached local image file when the image URL has not
    // changed (either from the previous in-memory product or on disk).
    final prevPath = previous?.localImagePath;
    String? reusablePath;
    if (urlUnchanged && nextKey != null) {
      if (prevPath != null &&
          prevPath.isNotEmpty &&
          File(prevPath).existsSync() &&
          File(prevPath).lengthSync() > 0) {
        reusablePath = prevPath;
      } else {
        final diskPath = ImageSyncService.getCachedLocalPath(
          product.id,
          product.resolvedImageUrl ?? nextUrl,
        );
        if (diskPath != null &&
            diskPath.isNotEmpty &&
            File(diskPath).existsSync() &&
            File(diskPath).lengthSync() > 0) {
          reusablePath = diskPath;
        }
      }
    }

    final hasValidExistingFile = reusablePath != null;

    // While an updated image is being downloaded into Android storage, keep
    // showing the previous valid local file (if any) so ProductImage does not
    // trigger a duplicate Image.network fetch or flash a broken image.
    final tempDisplayPath = hasValidExistingFile
        ? reusablePath
        : (nextKey != null &&
                prevPath != null &&
                prevPath.isNotEmpty &&
                File(prevPath).existsSync() &&
                File(prevPath).lengthSync() > 0
            ? prevPath
            : null);

    final immediateProduct = tempDisplayPath != null
        ? ProductModel.fromJson({
            ...product.toJson(),
            'local_image_path': tempDisplayPath,
          })
        : product;

    final byId = {for (final p in _products) p.id: p};
    byId[immediateProduct.id] = immediateProduct;
    final reconciledMods =
        (authoritativeModifierSets || immediateProduct.modifierSets.isNotEmpty)
            ? _reconcileModifierSetsFromProducts(
                products: [immediateProduct],
                baseModifiers: _modifiers,
                baseModifierSets: _modifierSets,
                unlinkMissingForProducts: authoritativeModifierSets,
              )
            : null;
    _republish(
      products: byId.values.toList(growable: false),
      modifiers: reconciledMods?.modifiers,
      modifierSets: reconciledMods?.modifierSets,
      modifierCatalogAuthoritative: authoritativeModifierSets,
    );

    final persisted = await repository.saveProduct(
      _businessId,
      immediateProduct,
      previousLocalPath: prevPath,
      previousImageUrl: prevUrl,
      syncImage: !hasValidExistingFile,
    );
    if (reconciledMods != null) {
      for (final m in reconciledMods.touchedModifiers) {
        await repository.saveModifier(_businessId, m);
      }
      for (final ms in reconciledMods.touchedSets) {
        await repository.saveModifierSet(_businessId, ms);
      }
    }

    // If image sync generated a new local path (or cleared a removed one) and
    // the product is still present in memory, republish so UI switches directly
    // to the local Android storage file.
    if (persisted.localImagePath != immediateProduct.localImagePath &&
        _byId.containsKey(persisted.id)) {
      final refreshedById = {for (final p in _products) p.id: p};
      refreshedById[persisted.id] = persisted;
      _republish(products: refreshedById.values.toList(growable: false));
    }
  }

  /// Associates a newly cached local image file with a product in-memory and
  /// asynchronously persists it to SQLite so subsequent app launches load it offline.
  Future<void> attachLocalImagePath(int productId, String localPath) async {
    final existing = _byId[productId];
    if (existing == null) return;
    if (existing.localImagePath == localPath) return;

    final updated = ProductModel.fromJson({
      ...existing.toJson(),
      'local_image_path': localPath,
    });

    final byId = {for (final p in _products) p.id: p};
    byId[productId] = updated;
    _republish(products: byId.values.toList(growable: false));

    // Persist to SQLite in background
    unawaited(repository.saveProducts(_businessId, [updated]));
  }

  /// Applies real-time stock updates received from WebSockets or order completion
  /// without re-downloading the entire catalog.
  Future<void> applyStockUpdates(List<Map<String, dynamic>> updates) async {
    if (updates.isEmpty) return;

    final byId = {for (final p in _products) p.id: p};
    bool changed = false;

    for (final raw in updates) {
      final prodId = raw['product_id'] is int
          ? raw['product_id'] as int
          : int.tryParse(raw['product_id']?.toString() ?? '');
      if (prodId == null || !byId.containsKey(prodId)) continue;

      final current = byId[prodId]!;
      final variationId = raw['variation_id'] is int
          ? raw['variation_id'] as int
          : int.tryParse(raw['variation_id']?.toString() ?? '');
      final newStock = raw['stock'] != null
          ? (raw['stock'] is int
              ? raw['stock'] as int
              : int.tryParse(raw['stock'].toString()))
          : null;
      final newStockStatus =
          raw['stock_status'] as String? ?? current.stockStatus;
      final trackStockRaw = raw['track_stock'];
      final newTrackStock = trackStockRaw != null
          ? (trackStockRaw == true ||
              trackStockRaw == 1 ||
              trackStockRaw == '1' ||
              trackStockRaw == 'true')
          : current.trackStock;

      final ProductModel modified;
      if (variationId != null && variationId > 0 && current.variations.isNotEmpty) {
        final nextVars = current.variations.map((v) {
          if (v.id != variationId) return v;
          return v.copyWith(
            stock: newStock,
            trackStock: trackStockRaw != null ? newTrackStock : v.trackStock,
            stockStatus: raw['stock_status'] as String? ?? v.stockStatus,
          );
        }).toList(growable: false);
        modified = current.copyWith(variations: nextVars);
      } else {
        modified = current.copyWith(
          stock: newStock,
          trackStock: newTrackStock,
          stockStatus: newStockStatus,
        );
      }

      byId[prodId] = modified;
      changed = true;
    }

    if (updates.isNotEmpty) {
      unawaited(
        StockStore.instance.applyServerUpdatedStocks(
          updates,
          businessId: _businessId.isNotEmpty ? _businessId : null,
        ),
      );
    }

    if (changed) {
      _republish(products: byId.values.toList(growable: false));
    }
  }

  /// Removes one product everywhere (in-memory state, SQLite, and its local
  /// image file in Android storage).
  Future<void> removeProduct(int id) async {
    if (!_byId.containsKey(id)) return;
    final previousLocalPath = _byId[id]?.localImagePath;

    _republish(
      products: _products.where((p) => p.id != id).toList(growable: false),
    );
    await repository.deleteProduct(
      _businessId,
      id,
      localImagePath: previousLocalPath,
    );
  }

  /// Adds or replaces one category, everywhere.
  ///
  /// A rename also has to reach the products filed under it: the ordering
  /// screens group by `categoryName`, so a product still carrying the old name
  /// would drop out of every tab until the next full refresh.
  Future<void> saveCategory(CategoryModel category) async {
    final byId = {for (final c in _categories) c.id: c};
    final previous = byId[category.id];
    byId[category.id] = category;

    final renamed = previous != null && previous.name != category.name;
    final touched = <ProductModel>[];
    final products = renamed
        ? _products.map((product) {
            if (product.categoryId != category.id) return product;
            final moved = _withCategory(product, category.id, category.name);
            touched.add(moved);
            return moved;
          }).toList(growable: false)
        : _products;

    _republish(products: products, categories: byId.values.toList(growable: false));

    await repository.saveCategory(_businessId, category);
    if (touched.isNotEmpty) {
      await repository.saveProducts(_businessId, touched);
    }
  }

  /// Removes one category, everywhere, and unfiles the products that were in it.
  ///
  /// Mirrors the server, where `products.category_id` is `ON DELETE SET NULL`:
  /// those products still exist and are still sellable, they simply have no
  /// category. Leaving them pointing at a category that is gone would show a
  /// tab that filters to nothing.
  Future<void> removeCategory(int id) async {
    final orphaned = <ProductModel>[];
    final products = _products.map((product) {
      if (product.categoryId != id) return product;
      final loose = _withCategory(product, null, null);
      orphaned.add(loose);
      return loose;
    }).toList(growable: false);

    _republish(
      products: products,
      categories: _categories.where((c) => c.id != id).toList(growable: false),
    );

    await repository.deleteCategory(_businessId, id, orphaned);
  }

  /// Adds or replaces one centralized Modifier, everywhere.
  Future<void> saveModifier(ModifierModel modifier) async {
    final biz = _businessId.isNotEmpty ? _businessId : await resolveBusinessId();
    _businessId = biz;
    final byId = {for (final m in _modifiers) m.id: m};
    byId[modifier.id] = modifier;
    final nextMods = byId.values.toList(growable: false);
    _republish(
      modifiers: nextMods,
      modifierCatalogAuthoritative: true,
    );
    await repository.saveModifier(biz, modifier);
  }

  /// Removes one centralized Modifier and unlinks it from cached Modifier Sets.
  Future<void> removeModifier(int id) async {
    final biz = _businessId.isNotEmpty ? _businessId : await resolveBusinessId();
    _businessId = biz;
    final nextMods =
        _modifiers.where((m) => m.id != id).toList(growable: false);
    final nextSets = _modifierSets.map((ms) {
      return ModifierSetModel(
        id: ms.id,
        businessId: ms.businessId,
        name: ms.name,
        minSelection: ms.minSelection,
        maxSelection: ms.maxSelection,
        status: ms.status,
        displayOrder: ms.displayOrder,
        productIds: ms.productIds,
        modifierIds: ms.modifierIds.where((mid) => mid != id).toList(growable: false),
        inlineModifiers:
            ms.inlineModifiers.where((m) => m.id != id).toList(growable: false),
        updatedAt: ms.updatedAt,
      );
    }).toList(growable: false);
    _republish(
      modifiers: nextMods,
      modifierSets: nextSets,
      modifierCatalogAuthoritative: true,
    );
    await repository.removeModifier(biz, id);
  }

  /// Adds or replaces one Modifier Set (with its product/modifier links), everywhere.
  Future<void> saveModifierSet(ModifierSetModel modifierSet) async {
    final biz = _businessId.isNotEmpty ? _businessId : await resolveBusinessId();
    _businessId = biz;
    final byId = {for (final s in _modifierSets) s.id: s};
    byId[modifierSet.id] = modifierSet;
    final nextSets = byId.values.toList(growable: false);
    _republish(
      modifierSets: nextSets,
      modifierCatalogAuthoritative: true,
    );
    await repository.saveModifierSet(biz, modifierSet);
  }

  /// Removes one Modifier Set, everywhere.
  Future<void> removeModifierSet(int id) async {
    final biz = _businessId.isNotEmpty ? _businessId : await resolveBusinessId();
    _businessId = biz;
    final nextSets =
        _modifierSets.where((s) => s.id != id).toList(growable: false);
    _republish(
      modifierSets: nextSets,
      modifierCatalogAuthoritative: true,
    );
    await repository.removeModifierSet(biz, id);
  }

  /// The same product, filed under a different category.
  ///
  /// Through JSON because [ProductModel] has no `copyWith`, and a hand-written
  /// one here would be a second place to forget a field when the model grows.
  static ProductModel _withCategory(
    ProductModel product,
    int? categoryId,
    String? categoryName,
  ) {
    return ProductModel.fromJson({
      ...product.toJson(),
      'category_id': categoryId,
      'category_name': categoryName,
    });
  }

  /// Publishes an edit to the in-memory state and tells the screens.
  ///
  /// Deliberately does not touch [_lastSyncedAt]: a local edit is not a sync,
  /// and letting it move the watermark would make a future delta sync skip
  /// everything the server changed in between.
  void _republish({
    List<ProductModel>? products,
    List<CategoryModel>? categories,
    List<ModifierModel>? modifiers,
    List<ModifierSetModel>? modifierSets,
    bool modifierCatalogAuthoritative = false,
  }) {
    _publish(
      products: products ?? _products,
      categories: categories ?? _categories,
      modifiers: modifiers,
      modifierSets: modifierSets,
      syncedAt: _lastSyncedAt,
      modifierCatalogAuthoritative: modifierCatalogAuthoritative,
    );
    notifyListeners();
  }

  /// Forgets the loaded catalogue, leaving the stored one alone.
  ///
  /// This is what signing out does. The rows on disk are stamped with the
  /// business they belong to, so isolation is already guaranteed at the next
  /// load — dropping them here as well would only punish the common case, where
  /// the same restaurant signs back in and should open onto a menu rather than
  /// a download.
  ///
  /// Whoever signs in next gets a fresh decision: same business, and the cache
  /// answers; different business, and [ProductRepository.loadFromCache] removes
  /// this one's rows before reading.
  void endSession() {
    _resetMemory();
    notifyListeners();
  }

  /// Drops everything, in memory and on disk, for every business.
  ///
  /// The in-memory half happens here and now; erasing the stored copy is left
  /// running and remembered in [_pendingWipe], which the next load waits on, so
  /// nothing sits on a spinner while a database is emptied and no later read
  /// races the erase.
  Future<void> clear() async {
    _pendingWipe = repository.clearCache();
    _resetMemory();
    notifyListeners();
  }

  void _resetMemory() {
    _products = const [];
    _menu = const [];
    _categories = const [];
    _modifiers = const [];
    _modifierSets = const [];
    _modifiersById = const {};
    _modifierSetsByProductId = const {};
    _hasModifierCatalogData = false;
    _categoryCounts = const {};
    _byId = const {};
    _haystacks = const [];
    _businessId = '';
    _status = ProductCatalogStatus.idle;
    _isRefreshing = false;
    _isStale = false;
    _lastError = null;
    _lastSyncedAt = null;
    _initialLoad = null;
    _filterKey = null;
    _filterResult = const [];
    _menuEvalKey = null;
    _evaluatedMenu = const [];
    _evaluatedHaystacks = const [];
    _evaluatedCounts = const {};
    _hasScheduledProducts = false;
  }

  void _publish({
    required List<ProductModel> products,
    required List<CategoryModel> categories,
    List<ModifierModel>? modifiers,
    List<ModifierSetModel>? modifierSets,
    DateTime? syncedAt,
    bool modifierCatalogAuthoritative = false,
  }) {
    _products = List<ProductModel>.unmodifiable(products);
    _categories = List<CategoryModel>.unmodifiable(categories);
    if (modifiers != null) {
      _modifiers = List<ModifierModel>.unmodifiable(modifiers);
    }
    if (modifierSets != null) {
      _modifierSets = List<ModifierSetModel>.unmodifiable(modifierSets);
    }
    _hasModifierCatalogData = modifierCatalogAuthoritative ||
        _hasModifierCatalogData ||
        _modifiers.isNotEmpty ||
        _modifierSets.isNotEmpty;

    _modifiersById = Map<int, ModifierModel>.unmodifiable({
      for (final m in _modifiers) m.id: m,
    });
    final byProd = <int, List<ResolvedModifierSet>>{};
    for (final ms in _modifierSets) {
      if (!ms.isActive) continue;
      final resolvedMods = <ModifierModel>[];
      if (_modifiersById.isNotEmpty) {
        for (final mid in ms.modifierIds) {
          final m = _modifiersById[mid];
          if (m != null && m.isActive) {
            resolvedMods.add(m);
          }
        }
      }
      if (resolvedMods.isEmpty && ms.inlineModifiers.isNotEmpty) {
        resolvedMods.addAll(ms.inlineModifiers.where((m) => m.isActive));
      }
      if (resolvedMods.isEmpty) continue;

      final resolvedSet = ResolvedModifierSet(
        modifierSet: ms,
        modifiers: List<ModifierModel>.unmodifiable(resolvedMods),
      );
      for (final pid in ms.productIds) {
        byProd.putIfAbsent(pid, () => <ResolvedModifierSet>[]).add(resolvedSet);
      }
    }
    _modifierSetsByProductId = Map<int, List<ResolvedModifierSet>>.unmodifiable(
      byProd.map(
        (k, v) => MapEntry<int, List<ResolvedModifierSet>>(
          k,
          List<ResolvedModifierSet>.unmodifiable(v),
        ),
      ),
    );

    _lastSyncedAt = syncedAt ?? _lastSyncedAt;

    final menu = ServingScheduleHelper.sortByServingSequence(
      products.where((p) => p.isActive),
    );
    _menu = List.unmodifiable(menu);
    _haystacks = List.unmodifiable(menu.map(productSearchText));
    _hasScheduledProducts = menu.any((p) => p.hasServingSchedule);
    _byId = Map.unmodifiable({for (final p in products) p.id: p});

    _categoryCounts = Map.unmodifiable(_buildCategoryCounts(menu, categories));

    // Anything memoised was computed against the catalogue this just replaced.
    _menuEvalKey = null;
    _evaluatedMenu = const [];
    _evaluatedHaystacks = const [];
    _evaluatedCounts = const {};
    _filterKey = null;
    _filterResult = const [];
  }

  Map<String, int> _buildCategoryCounts(
    List<ProductModel> menu,
    List<CategoryModel> categories,
  ) {
    final counts = <String, int>{kAllCategories: menu.length};
    for (final category in categories) {
      counts[category.name] = 0;
    }
    for (final product in menu) {
      final name = product.categoryName;
      if (name == null) continue;
      counts[name] = (counts[name] ?? 0) + 1;
    }
    return counts;
  }

  static String _minuteKey(DateTime dt) =>
      '${dt.year}-${dt.month}-${dt.day}T${dt.hour}:${dt.minute}';

  ({
    String key,
    List<ProductModel> menu,
    List<String> haystacks,
    Map<String, int> counts,
  }) _resolveAvailableMenu([DateTime? moment]) {
    if (!_hasScheduledProducts) {
      return (
        key: 'all',
        menu: _menu,
        haystacks: _haystacks,
        counts: _categoryCounts,
      );
    }

    final now = moment ?? clock();
    final timeKey = moment != null
        ? '${now.year}-${now.month}-${now.day}T${now.hour}:${now.minute}:${now.second}'
        : _minuteKey(now);

    if (_menuEvalKey == timeKey) {
      return (
        key: timeKey,
        menu: _evaluatedMenu,
        haystacks: _evaluatedHaystacks,
        counts: _evaluatedCounts,
      );
    }

    final availMenu = <ProductModel>[];
    final availHaystacks = <String>[];
    for (var i = 0; i < _menu.length; i++) {
      final p = _menu[i];
      if (!ServingScheduleHelper.isProductAvailableAt(p, now)) continue;
      availMenu.add(p);
      availHaystacks.add(_haystacks[i]);
    }

    _menuEvalKey = timeKey;
    _evaluatedMenu = List.unmodifiable(availMenu);
    _evaluatedHaystacks = List.unmodifiable(availHaystacks);
    _evaluatedCounts = Map.unmodifiable(
      _buildCategoryCounts(_evaluatedMenu, _categories),
    );

    return (
      key: timeKey,
      menu: _evaluatedMenu,
      haystacks: _evaluatedHaystacks,
      counts: _evaluatedCounts,
    );
  }

  // ── Search and filtering ────────────────────────────────────

  String? _filterKey;
  List<ProductModel> _filterResult = const [];

  /// The menu products matching a category, search box, and active serving
  /// schedule, ordered by `serving_sequence`.
  List<ProductModel> filter({
    String categoryName = kAllCategories,
    String query = '',
    DateTime? now,
  }) {
    final resolved = _resolveAvailableMenu(now);
    final trimmed = query.trim().toLowerCase();
    final key = '${resolved.key}\u0000$categoryName\u0000$trimmed';
    if (_filterKey == key) return _filterResult;

    final all = categoryName == kAllCategories;
    final menu = resolved.menu;
    final haystacks = resolved.haystacks;
    final result = <ProductModel>[];

    for (var i = 0; i < menu.length; i++) {
      final product = menu[i];
      if (!all && product.categoryName != categoryName) continue;
      if (trimmed.isNotEmpty && !haystacks[i].contains(trimmed)) continue;
      result.add(product);
    }

    _filterKey = key;
    _filterResult = List.unmodifiable(result);
    return _filterResult;
  }

  /// Puts the catalogue back to a just-started state.
  ///
  /// Only for tests: this is a singleton, so without it one test's catalogue
  /// would answer the next one's first load and no request would be made.
  ///
  /// Unlike [clear] this waits for the wipe to finish. A test's `setUp` runs
  /// outside the fake clock its body runs under, so a wipe left in flight would
  /// be a future the test can never complete — and the first load, which waits
  /// on it, would hang rather than fetch.
  @visibleForTesting
  Future<void> resetForTests() async {
    clock = () => DateTime.now();
    await clear();
    await _pendingWipe;
    _pendingWipe = null;
  }
}
