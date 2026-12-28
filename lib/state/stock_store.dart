import 'dart:async';
import 'package:flutter/foundation.dart';

import '../data/product_repository.dart';
import '../models/product_model.dart';
import '../models/product_variation_model.dart';
import '../models/stock_record_model.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/stock_service.dart';

/// Shared state holder for centralized `stocks` quantities in the POS app.
/// Backed ONLY by the local SQLite `stocks` table and `/api/stocks` API —
/// never mutates `products`, `products.payload`, or `product_variations` SQLite tables.
class StockStore extends ChangeNotifier {
  StockStore._();
  static final StockStore instance = StockStore._();

  final Map<String, int> _qtyByKey = {};
  final Map<String, StockRecord> _serverRecordsByKey = {};
  String _loadedBusinessId = '';
  bool _loaded = false;
  bool _isLoading = false;
  Future<void>? _inFlight;

  bool get isLoaded => _loaded;
  bool get isLoading => _isLoading;
  Map<String, int> get quantitiesByKey => Map.unmodifiable(_qtyByKey);
  List<StockRecord> get serverRecords =>
      List<StockRecord>.unmodifiable(_serverRecordsByKey.values);

  Future<String> _resolveBusinessId() async {
    return (await AuthService.instance.getBusinessId())?.trim() ?? '';
  }

  /// Loads cached quantities from SQLite `stocks` table without hitting the network.
  Future<void> loadFromSqlite({int? locationId}) async {
    final bizId = await _resolveBusinessId();
    if (bizId.isEmpty) return;
    if (_loadedBusinessId != bizId) {
      _serverRecordsByKey.clear();
    }
    final cached = await ProductRepository.instance.readStocks(
      bizId,
      locationId: locationId,
    );
    _qtyByKey
      ..clear()
      ..addAll(cached);
    _loadedBusinessId = bizId;
    _loaded = true;
    notifyListeners();
  }

  /// Loads cached quantities from SQLite `stocks` table without hitting the network.
  Future<void> ensureLoaded({bool forceRefresh = false}) async {
    final bizId = await _resolveBusinessId();
    if (bizId.isEmpty) return;

    if (_loaded && _loadedBusinessId == bizId && !forceRefresh) return;

    if (!forceRefresh) {
      final cached = await ProductRepository.instance.readStocks(bizId);
      _qtyByKey
        ..clear()
        ..addAll(cached);
      _loadedBusinessId = bizId;
      _loaded = true;
      notifyListeners();
      return;
    }

    await refreshFromServer();
  }

  /// Fetches live stock records from `GET /api/stocks` and persists ONLY to
  /// SQLite `stocks` table (falls back to SQLite `stocks` when offline).
  Future<bool> refreshFromServer({int? locationId}) {
    if (_inFlight != null) {
      return _inFlight!.then((_) => true);
    }
    final completer = Completer<void>();
    _inFlight = completer.future;

    () async {
      _isLoading = true;
      notifyListeners();
      try {
        final bizId = await _resolveBusinessId();
        if (bizId.isEmpty) return;

        if (AppModeController.instance.isOfflineMode) {
          final cached = await ProductRepository.instance.readStocks(
            bizId,
            locationId: locationId,
          );
          _qtyByKey
            ..clear()
            ..addAll(cached);
          _loadedBusinessId = bizId;
          _loaded = true;
          return;
        }

        final res = await StockService.instance.fetchStocks(locationId: locationId);
        if (res['success'] == true && res['stocks'] is List<StockRecord>) {
          final records = res['stocks'] as List<StockRecord>;
          final nextQtyMap = <String, int>{};
          final nextRecMap = <String, StockRecord>{};

          for (final rec in records) {
            nextRecMap[rec.key] = rec;
            if (rec.hasStockRecord && rec.stock != null) {
              nextQtyMap[rec.key] = rec.stock!;
            }
          }

          _serverRecordsByKey
            ..clear()
            ..addAll(nextRecMap);
          _qtyByKey
            ..clear()
            ..addAll(nextQtyMap);
          _loadedBusinessId = bizId;
          _loaded = true;

          await ProductRepository.instance.replaceStocks(
            bizId,
            nextQtyMap,
            locationId: locationId,
          );
        } else {
          final cached = await ProductRepository.instance.readStocks(
            bizId,
            locationId: locationId,
          );
          if (cached.isNotEmpty) {
            _qtyByKey
              ..clear()
              ..addAll(cached);
            _loadedBusinessId = bizId;
            _loaded = true;
          }
        }
      } catch (e) {
        debugPrint('StockStore refresh error: $e');
      } finally {
        _isLoading = false;
        _inFlight = null;
        if (!completer.isCompleted) completer.complete();
        notifyListeners();
      }
    }();

    return _inFlight!.then((_) => _serverRecordsByKey.isNotEmpty || _loaded);
  }

  /// Updates one product or variation stock entry strictly in SQLite `stocks`
  /// table (no writes to `products` / `products.payload` / `product_variations`).
  Future<void> upsertStockLocal({
    String? businessId,
    int? locationId,
    required int productId,
    int? variationId,
    required int stock,
    bool? trackStock,
    String? stockStatus,
    StockRecord? serverRecord,
  }) async {
    final bizId = (businessId != null && businessId.trim().isNotEmpty)
        ? businessId.trim()
        : await _resolveBusinessId();
    if (bizId.isEmpty) return;

    final key = StockRecord.scopeKey(productId, variationId: variationId);
    _qtyByKey[key] = stock;
    if (serverRecord != null) {
      _serverRecordsByKey[key] = serverRecord;
    } else if (_serverRecordsByKey.containsKey(key)) {
      _serverRecordsByKey[key] = _serverRecordsByKey[key]!.copyWith(
        hasStockRecord: true,
        stock: stock,
        trackStock: trackStock,
        availabilityStatus: stockStatus,
        hasAvailabilityStatus: stockStatus != null ? true : null,
        stockStatus: stockStatus == 'OutOfStock' ? 'OutOfStock' : null,
      );
    }
    _loadedBusinessId = bizId;
    _loaded = true;
    notifyListeners();

    await ProductRepository.instance.upsertStocks(
      bizId,
      [(productId: productId, variationId: variationId, stock: stock, updatedAt: DateTime.now().toIso8601String())],
      locationId: locationId,
    );
  }

  /// Applies `updated_stocks` array returned by backend HTTP responses
  /// (`/api/orders`, `/api/orders/:id/status`, `/api/orders/:id/refund`, etc.)
  /// strictly to the SQLite `stocks` table without touching product payloads.
  Future<void> applyServerUpdatedStocks(
    dynamic rawUpdates, {
    String? businessId,
    int? locationId,
  }) async {
    if (rawUpdates is! List || rawUpdates.isEmpty) return;
    final bizId = (businessId != null && businessId.trim().isNotEmpty)
        ? businessId.trim()
        : await _resolveBusinessId();
    if (bizId.isEmpty) return;

    final entries = <({int productId, int? variationId, int stock, String? updatedAt})>[];
    final nowIso = DateTime.now().toIso8601String();

    for (final raw in rawUpdates) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final pid = int.tryParse(map['product_id']?.toString() ?? '') ?? 0;
      if (pid <= 0) continue;
      final vid = int.tryParse(map['variation_id']?.toString() ?? '');
      final cleanVid = (vid != null && vid > 0) ? vid : null;
      final stockVal = int.tryParse(map['stock']?.toString() ?? '');
      if (stockVal == null) continue;

      final key = StockRecord.scopeKey(pid, variationId: cleanVid);
      _qtyByKey[key] = stockVal;
      if (_serverRecordsByKey.containsKey(key)) {
        final rawAvail = map['availability_status']?.toString().trim();
        final rawStatus = map['stock_status']?.toString().trim();
        final trackRaw = map['track_stock'];
        final nextTrack = trackRaw != null
            ? (trackRaw == true ||
                trackRaw == 1 ||
                trackRaw == '1' ||
                trackRaw.toString().toLowerCase() == 'true')
            : null;
        final nextAvail = (rawAvail == 'InStock' || rawAvail == 'OutOfStock')
            ? rawAvail
            : (rawStatus == 'InStock' || rawStatus == 'OutOfStock'
                ? rawStatus
                : null);
        _serverRecordsByKey[key] = _serverRecordsByKey[key]!.copyWith(
          hasStockRecord: true,
          stock: stockVal,
          trackStock: nextTrack,
          availabilityStatus: nextAvail,
          hasAvailabilityStatus: nextAvail != null ? true : null,
          stockStatus: rawStatus,
          updatedAt: nowIso,
        );
      }
      entries.add((
        productId: pid,
        variationId: cleanVid,
        stock: stockVal,
        updatedAt: nowIso,
      ));
    }

    if (entries.isEmpty) return;
    _loadedBusinessId = bizId;
    _loaded = true;
    notifyListeners();

    await ProductRepository.instance.upsertStocks(
      bizId,
      entries,
      locationId: locationId,
    );
  }

  /// Adjusts local SQLite `stocks` rows directly during offline orders/deletions.
  Future<void> adjustOfflineStocksDelta(
    String businessId,
    Map<String, int> deltaByScopeKey, {
    int? locationId,
  }) async {
    if (deltaByScopeKey.isEmpty || businessId.trim().isEmpty) return;

    for (final entry in deltaByScopeKey.entries) {
      if (entry.value == 0) continue;
      final cur = _qtyByKey[entry.key] ?? 0;
      final next = (cur - entry.value).clamp(0, 9999999);
      _qtyByKey[entry.key] = next;
      if (_serverRecordsByKey.containsKey(entry.key)) {
        _serverRecordsByKey[entry.key] = _serverRecordsByKey[entry.key]!.copyWith(
          hasStockRecord: true,
          stock: next,
        );
      }
    }
    notifyListeners();

    await ProductRepository.instance.adjustStocksDeltaOnly(
      businessId: businessId,
      locationId: locationId,
      deltaByScopeKey: deltaByScopeKey,
    );
  }

  /// Returns exact stock from `stocks` store if present, otherwise `null`.
  int? stockFor(int productId, {int? variationId}) {
    final key = StockRecord.scopeKey(productId, variationId: variationId);
    if (_qtyByKey.containsKey(key)) return _qtyByKey[key];
    return _serverRecordsByKey[key]?.stock;
  }

  bool hasStockRecord(int productId, {int? variationId}) {
    final key = StockRecord.scopeKey(productId, variationId: variationId);
    return _qtyByKey.containsKey(key) ||
        (_serverRecordsByKey[key]?.hasStockRecord ?? false);
  }

  /// Builds unified [StockCatalogItem] rows covering both standalone products
  /// and individual product variations using quantities strictly from the
  /// centralized `stocks` store.
  List<StockCatalogItem> buildCatalogItems(List<ProductModel> catalogProducts) {
    final catalogById = <int, ProductModel>{
      for (final p in catalogProducts) p.id: p,
    };

    if (_serverRecordsByKey.isNotEmpty) {
      final items = <StockCatalogItem>[];
      for (final rec in _serverRecordsByKey.values) {
        var prod = catalogById[rec.productId];
        ProductVariationModel? matchedVar;
        if (rec.variationId != null && rec.variationId! > 0) {
          matchedVar = prod?.findVariationById(rec.variationId!);
          matchedVar ??= ProductVariationModel(
            id: rec.variationId!,
            productId: rec.productId,
            variationKey: '${rec.variationId}',
            combinationLabel: rec.variationLabel ?? '#${rec.variationId}',
            sku: rec.sku ?? '',
            barcode: rec.barcode,
            price: rec.price,
            stock: _qtyByKey[rec.key] ?? rec.stock,
            trackStock: rec.trackStock,
            stockStatus: rec.stockStatus,
            status: rec.status,
          );
        }
        prod ??= ProductModel(
          id: rec.productId,
          name: rec.productName,
          price: rec.price,
          categoryId: rec.categoryId,
          categoryName: rec.categoryName,
          imageUrl: rec.imageUrl,
          sku: rec.variationId == null ? rec.sku : null,
          barcode: rec.variationId == null ? rec.barcode : null,
          trackStock: rec.trackStock,
          stock: rec.stock,
          stockStatus: rec.stockStatus,
          status: rec.status,
          hasVariations: rec.variationId != null && rec.variationId! > 0,
        );
        final hasRec = _qtyByKey.containsKey(rec.key) || rec.hasStockRecord;
        final qty = _qtyByKey[rec.key] ?? rec.stock;
        final catalogAvail = matchedVar?.stockStatus ?? prod.stockStatus;
        final availabilityStatus = rec.hasAvailabilityStatus
            ? rec.availabilityStatus
            : (catalogAvail == 'OutOfStock' ? 'OutOfStock' : rec.availabilityStatus);
        final derivedStatus = !rec.trackStock
            ? 'InStock'
            : ((!hasRec || (qty ?? 0) <= 0) ? 'OutOfStock' : 'InStock');
        final effectiveStatus =
            availabilityStatus == 'OutOfStock' ? 'OutOfStock' : derivedStatus;
        items.add(
          StockCatalogItem(
            product: prod,
            variation: matchedVar,
            trackStock: rec.trackStock,
            hasStockRecord: hasRec,
            stock: qty,
            stockStatus: effectiveStatus,
            availabilityStatus: availabilityStatus,
            price: matchedVar?.price ?? rec.price,
            sku: matchedVar?.sku ?? rec.sku ?? prod.sku,
            barcode: matchedVar?.barcode ?? rec.barcode ?? prod.barcode,
            status: matchedVar?.status ?? rec.status,
          ),
        );
      }
      return items;
    }

    final items = <StockCatalogItem>[];
    for (final p in catalogProducts) {
      if (p.hasVariations && p.variations.isNotEmpty) {
        for (final v in p.variations) {
          final key = StockRecord.scopeKey(p.id, variationId: v.id);
          final hasRec = _qtyByKey.containsKey(key) || (!_loaded && v.stock != null);
          final qty = _qtyByKey.containsKey(key)
              ? _qtyByKey[key]
              : (_loaded ? (v.trackStock ? 0 : null) : v.stock);
          final availabilityStatus =
              v.stockStatus == 'OutOfStock' ? 'OutOfStock' : 'InStock';
          final derivedStatus = !v.trackStock
              ? 'InStock'
              : ((!hasRec || (qty ?? 0) <= 0) ? 'OutOfStock' : 'InStock');
          final effectiveStatus =
              availabilityStatus == 'OutOfStock' ? 'OutOfStock' : derivedStatus;
          items.add(
            StockCatalogItem(
              product: p,
              variation: v,
              trackStock: v.trackStock,
              hasStockRecord: hasRec,
              stock: qty,
              stockStatus: effectiveStatus,
              availabilityStatus: availabilityStatus,
              price: v.price,
              sku: v.sku.isNotEmpty ? v.sku : p.sku,
              barcode: v.barcode ?? p.barcode,
              status: v.status,
            ),
          );
        }
      } else {
        final key = StockRecord.scopeKey(p.id);
        final hasRec = _qtyByKey.containsKey(key) || (!_loaded && p.stock != null);
        final qty = _qtyByKey.containsKey(key)
            ? _qtyByKey[key]
            : (_loaded ? (p.trackStock ? 0 : null) : p.stock);
        final availabilityStatus =
            p.stockStatus == 'OutOfStock' ? 'OutOfStock' : 'InStock';
        final derivedStatus = !p.trackStock
            ? 'InStock'
            : ((!hasRec || (qty ?? 0) <= 0) ? 'OutOfStock' : 'InStock');
        final effectiveStatus =
            availabilityStatus == 'OutOfStock' ? 'OutOfStock' : derivedStatus;
        items.add(
          StockCatalogItem(
            product: p,
            variation: null,
            trackStock: p.trackStock,
            hasStockRecord: hasRec,
            stock: qty,
            stockStatus: effectiveStatus,
            availabilityStatus: availabilityStatus,
            price: p.price,
            sku: p.sku,
            barcode: p.barcode,
            status: p.status,
          ),
        );
      }
    }
    return items;
  }

  /// Effective available quantity used for offline checks / grid caps:
  /// returns `null` when Track Stock is disabled.
  int? effectiveAvailableStock(
    ProductModel product, {
    ProductVariationModel? variation,
  }) {
    final tracked = variation != null ? variation.trackStock : product.trackStock;
    if (!tracked) return null;
    final fromStore = stockFor(product.id, variationId: variation?.id);
    if (fromStore != null) return fromStore;
    if (_loaded) return 0; // Tracked item missing in stocks table -> 0
    return variation != null ? (variation.stock ?? 0) : (product.stock ?? 0);
  }

  /// Evaluates out-of-stock state from both centralized `stocks` quantities
  /// (for tracked items) and explicit Availability status (`OutOfStock`).
  bool isProductOutOfStock(
    ProductModel product, {
    ProductVariationModel? variation,
  }) {
    if (variation != null) {
      final key = StockRecord.scopeKey(product.id, variationId: variation.id);
      final rec = _serverRecordsByKey[key];
      final availOut = rec != null && rec.hasAvailabilityStatus
          ? rec.availabilityStatus == 'OutOfStock'
          : variation.stockStatus == 'OutOfStock';
      if (availOut) return true;
      if (variation.trackStock) {
        return (effectiveAvailableStock(product, variation: variation) ?? 0) <= 0;
      }
      return false;
    }
    if (product.hasVariationOptions) {
      final active = product.activeVariations;
      if (active.isEmpty) return true;
      return active.every((v) => isProductOutOfStock(product, variation: v));
    }
    final key = StockRecord.scopeKey(product.id);
    final rec = _serverRecordsByKey[key];
    final availOut = rec != null && rec.hasAvailabilityStatus
        ? rec.availabilityStatus == 'OutOfStock'
        : product.stockStatus == 'OutOfStock';
    if (availOut) return true;
    if (product.trackStock) {
      return (effectiveAvailableStock(product) ?? 0) <= 0;
    }
    return false;
  }

  /// True when the product or selected variation is active and in stock.
  bool isProductSellable(
    ProductModel product, {
    ProductVariationModel? variation,
  }) {
    final active = variation != null ? variation.isActive : product.isActive;
    return active && !isProductOutOfStock(product, variation: variation);
  }

  @visibleForTesting
  void resetForTests() {
    _qtyByKey.clear();
    _serverRecordsByKey.clear();
    _loadedBusinessId = '';
    _loaded = false;
    _isLoading = false;
    _inFlight = null;
  }
}
