import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../constants/app_constants.dart';
import '../models/product_model.dart';

// ══════════════════════════════════════════════════════
//  IMAGE SYNC SERVICE
//
//  Downloads product images during a sync and stores them in
//  the app-specific private Android/desktop storage so the POS
//  displays product images directly from local storage without
//  repeatedly loading them from the API.
//
//  Storage layout:
//    getApplicationSupportDirectory()/product_images/
//      product_<id>_<syncToken>_<urlHash>.<ext>
//
//  Full refresh strategy (replaceAllImages):
//    1. Download all latest product images into a temporary
//       staging directory (.staging_<syncToken>/) while the
//       previously cached images remain readable on disk (so
//       the UI never displays broken images during sync).
//    2. Delete ALL previously stored product images from local
//       storage and evict them from Flutter's ImageCache.
//    3. Atomically move all freshly downloaded images from the
//       staging directory into product_images/ and remove the
//       staging directory.
//
//  Single-product edits & deletes:
//    • Updating a product image downloads the new file and
//      deletes the old image file from Android storage.
//    • Deleting a product or clearing its image deletes the
//      old image file from Android storage immediately.
// ══════════════════════════════════════════════════════

class ImageSyncService {
  ImageSyncService._();
  static final ImageSyncService instance = ImageSyncService._();

  /// Overridable for tests.
  @visibleForTesting
  http.Client client = http.Client();

  /// Maximum parallel image downloads during a sync.
  static const int _maxConcurrent = 6;

  /// Per-image download timeout.
  static const Duration _downloadTimeout = Duration(seconds: 20);

  /// Prefix used for staging subdirectories during atomic full syncs.
  static const String _stagingPrefix = '.staging_';

  static String? _cachedImagesDirPath;

  /// Monotonically increasing counter combined with timestamp so consecutive
  /// syncs within the same microsecond still produce distinct filenames.
  static int _tokenCounter = 0;

  /// Serializes directory-mutating operations so concurrent syncs/deletes
  /// never race or leave behind duplicate/orphaned images.
  Future<void>? _activeOp;

  /// Cached images directory path if already resolved.
  static String? get cachedImagesDirPath => _cachedImagesDirPath;

  /// Explicitly sets the images directory path (useful for testing or early startup).
  static void setImagesDirPath(String path) {
    _cachedImagesDirPath = p.normalize(path);
  }

  /// Ensures the image storage directory is initialized and cached in memory.
  /// Resolves the platform directory (private app storage on Android, AppData on
  /// Windows) and creates it if it doesn't exist yet. Safe to call multiple times.
  Future<String> initialize() async {
    final dir = await _imagesDir();
    return dir.path;
  }

  /// Opens the images directory in the platform's file explorer.
  /// On Windows, this opens Windows File Explorer directly at the `product_images` folder.
  Future<bool> openImagesFolder() async {
    try {
      final dir = await _imagesDir();
      if (Platform.isWindows) {
        await Process.run('explorer.exe', [dir.path]);
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('ImageSync: failed to open images folder: $e');
      return false;
    }
  }

  /// Returns diagnostic statistics about local cached product images.
  Future<Map<String, dynamic>> getCacheStats() async {
    try {
      final dir = await _imagesDir();
      var count = 0;
      var totalBytes = 0;
      if (dir.existsSync()) {
        final entities = dir.listSync();
        for (final entity in entities) {
          if (entity is File && p.basename(entity.path).startsWith('product_')) {
            count++;
            totalBytes += entity.lengthSync();
          }
        }
      }
      return {
        'path': dir.path,
        'count': count,
        'sizeBytes': totalBytes,
      };
    } catch (_) {
      return {
        'path': _cachedImagesDirPath ?? '',
        'count': 0,
        'sizeBytes': 0,
      };
    }
  }

  /// Returns a host-independent canonical key for [rawOrResolvedUrl].
  ///
  /// Local uploads always carry `/uploads/...` with a server-generated unique
  /// filename on every upload. Comparing and hashing this canonical path ensures
  /// that switching LAN IPs or ngrok tunnel hostnames never invalidates already
  /// cached local images on Android storage.
  static String? canonicalImageKey(String? rawOrResolvedUrl) {
    final trimmed = rawOrResolvedUrl?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    final uploadsMatch = RegExp(r'/uploads/[^?#\s]+').firstMatch(trimmed);
    if (uploadsMatch != null) {
      return uploadsMatch.group(0)!;
    }
    return trimmed;
  }

  /// Returns all acceptable URL hashes for [imageUrl] (canonical path hash first,
  /// plus legacy full-URL hash so previously cached files on existing installs
  /// are reused immediately without re-downloading).
  static Set<String> _candidateUrlHashes(String imageUrl) {
    final trimmed = imageUrl.trim();
    final hashes = <String>{};
    final canonical = canonicalImageKey(trimmed);
    if (canonical != null && canonical.isNotEmpty) {
      hashes.add(_hashUrl(canonical));
    }
    if (trimmed.isNotEmpty) {
      hashes.add(_hashUrl(trimmed));
    }
    return hashes;
  }

  /// Synchronously checks if a cached image file for [productId] and [imageUrl]
  /// exists on disk and matches the current image URL hash.
  ///
  /// Returns null whenever [imageUrl] is null/empty or no file matching that
  /// exact URL hash exists, ensuring deleted or outdated images are never
  /// returned for a product whose image was removed or updated.
  static String? getCachedLocalPath(int productId, String? imageUrl) {
    final dirPath = _cachedImagesDirPath;
    if (dirPath == null) return null;

    final remoteUrl = imageUrl?.trim();
    if (remoteUrl == null || remoteUrl.isEmpty) return null;

    final dir = Directory(dirPath);
    if (!dir.existsSync()) return null;

    final hashes = _candidateUrlHashes(remoteUrl);
    final ext = _extensionFromUrl(remoteUrl);

    // Fast path: legacy deterministic filename `product_<id>_<hash><ext>`.
    for (final urlHash in hashes) {
      final legacyFile = File(
        p.normalize(p.join(dirPath, 'product_${productId}_$urlHash$ext')),
      );
      if (legacyFile.existsSync() && legacyFile.lengthSync() > 0) {
        return legacyFile.path;
      }
    }

    // Current timestamped filename `product_<id>_<syncToken>_<hash><ext>`
    // (or any recognized extension matching the exact URL hash).
    final prefix = 'product_${productId}_';
    try {
      final entities = dir.listSync();
      for (final entity in entities) {
        if (entity is File) {
          final name = p.basename(entity.path);
          if (!name.startsWith(prefix)) continue;
          for (final urlHash in hashes) {
            if ((name.contains('_$urlHash.') || name.startsWith('url_$urlHash.')) &&
                entity.lengthSync() > 0) {
              return p.normalize(entity.path);
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  /// Synchronously finds a cached local image file by [imageUrl] alone (used by
  /// analytics/dashboard views that only receive an image URL instead of a full
  /// [ProductModel]). Returns null if not cached locally.
  static String? getCachedLocalPathByUrl(String? imageUrl) {
    final dirPath = _cachedImagesDirPath;
    if (dirPath == null) return null;

    final remoteUrl = imageUrl?.trim();
    if (remoteUrl == null || remoteUrl.isEmpty) return null;

    final dir = Directory(dirPath);
    if (!dir.existsSync()) return null;

    final hashes = _candidateUrlHashes(remoteUrl);
    final resolved = AppConstants.resolveImageUrl(remoteUrl);
    if (resolved != null && resolved.isNotEmpty) {
      hashes.addAll(_candidateUrlHashes(resolved));
    }

    try {
      final entities = dir.listSync();
      for (final entity in entities) {
        if (entity is File) {
          final name = p.basename(entity.path);
          if (!name.startsWith('product_') && !name.startsWith('url_')) continue;
          for (final urlHash in hashes) {
            if ((name.contains('_$urlHash.') || name.startsWith('url_$urlHash.')) &&
                entity.lengthSync() > 0) {
              return p.normalize(entity.path);
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  final Map<String, Future<String?>> _inFlightDownloads = {};
  final Set<String> _permanentlyFailedKeys = {};

  /// Ensures an image for [product] is downloaded and stored in Android storage.
  /// Deduplicates concurrent download requests and never calls the network if
  /// a valid file already exists locally.
  Future<String?> ensureCachedLocally(ProductModel product) async {
    final remoteUrl = product.resolvedImageUrl?.trim();
    if (remoteUrl == null || remoteUrl.isEmpty) return null;

    final key = canonicalImageKey(remoteUrl) ?? remoteUrl;
    if (_permanentlyFailedKeys.contains(key)) return null;

    final cached = getCachedLocalPath(product.id, remoteUrl);
    if (cached != null && cached.isNotEmpty && File(cached).existsSync()) {
      return cached;
    }

    if (_inFlightDownloads.containsKey(key)) {
      return _inFlightDownloads[key];
    }

    final future = () async {
      try {
        final dir = await _imagesDir();
        final syncToken = _nextSyncToken();
        final filename = await _downloadProductToDir(
          product,
          dir,
          syncToken: syncToken,
        );
        if (filename != null) {
          final fullPath = p.normalize(p.join(dir.path, filename));
          return fullPath;
        } else {
          _permanentlyFailedKeys.add(key);
          return null;
        }
      } catch (e) {
        debugPrint('ImageSync: ensureCachedLocally failed for product ${product.id}: $e');
        return null;
      } finally {
        _inFlightDownloads.remove(key);
      }
    }();

    _inFlightDownloads[key] = future;
    return future;
  }

  /// Ensures a remote image URL is cached locally on disk (for dashboard/analytics).
  Future<String?> ensureCachedByUrl(String imageUrl) async {
    final remoteUrl = AppConstants.resolveImageUrl(imageUrl)?.trim() ?? imageUrl.trim();
    if (remoteUrl.isEmpty) return null;

    final key = canonicalImageKey(remoteUrl) ?? remoteUrl;
    if (_permanentlyFailedKeys.contains(key)) return null;

    final cached = getCachedLocalPathByUrl(remoteUrl);
    if (cached != null && cached.isNotEmpty && File(cached).existsSync()) {
      return cached;
    }

    if (_inFlightDownloads.containsKey(key)) {
      return _inFlightDownloads[key];
    }

    final future = () async {
      try {
        final dir = await _imagesDir();
        final uri = Uri.tryParse(remoteUrl);
        if (uri == null || !uri.hasScheme) return null;

        final response = await client
            .get(uri, headers: AppConstants.apiHeaders)
            .timeout(_downloadTimeout);
        if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
          final contentType = (response.headers['content-type'] ?? '').toLowerCase();
          if (contentType.contains('text/html') ||
              contentType.contains('application/json') ||
              contentType.contains('text/plain')) {
            _permanentlyFailedKeys.add(key);
            return null;
          }
          final ext = _extensionFromContentType(contentType) ?? _extensionFromUrl(remoteUrl);
          final urlHash = _hashUrl(key);
          final filename = 'url_$urlHash$ext';
          final file = File(p.normalize(p.join(dir.path, filename)));
          file.writeAsBytesSync(response.bodyBytes, flush: true);
          return file.path;
        } else if (response.statusCode >= 400 && response.statusCode < 500) {
          _permanentlyFailedKeys.add(key);
          return null;
        }
        return null;
      } catch (e) {
        debugPrint('ImageSync: ensureCachedByUrl failed: $e');
        return null;
      } finally {
        _inFlightDownloads.remove(key);
      }
    }();

    _inFlightDownloads[key] = future;
    return future;
  }

  // ── Public API ─────────────────────────────────────────────

  /// Complete image synchronization on every product refresh:
  ///
  /// 1. Downloads all images for the newly fetched [products] into a temporary
  ///    staging folder so currently displayed images stay intact during sync.
  /// 2. Deletes ALL previously stored product images from local storage and
  ///    evicts them from Flutter's in-memory image cache.
  /// 3. Moves all newly downloaded images into local storage with newly
  ///    generated local paths and returns the enriched [ProductModel] list.
  ///
  /// Products without an image URL or whose download fails receive
  /// `localImagePath: null` cleanly without leaving partial/corrupt files.
  Future<List<ProductModel>> replaceAllImages(List<ProductModel> products) {
    return _runExclusive(() async {
      final dir = await _imagesDir();
      _cleanupStaleStagingDirs(dir);

      final hasAnyRemoteImage = products.any(
        (prod) => (prod.resolvedImageUrl?.trim().isNotEmpty ?? false),
      );
      if (products.isEmpty || !hasAnyRemoteImage) {
        _deleteAllImageFiles(dir);
        if (products.isEmpty) return const <ProductModel>[];
        return products
            .map((prod) => _withLocalPath(prod, null))
            .toList(growable: false);
      }

      final syncToken = _nextSyncToken();
      final stagingDir = Directory(
        p.normalize(p.join(dir.path, '$_stagingPrefix$syncToken')),
      );
      stagingDir.createSync(recursive: true);

      // Map of product index -> staged filename (only for successful downloads).
      final stagedFilenames = List<String?>.filled(products.length, null);

      try {
        // Phase 1: Download all product images into staging (old images remain
        // untouched in `dir` while this runs, preventing broken images in UI).
        for (var start = 0; start < products.length; start += _maxConcurrent) {
          final end = (start + _maxConcurrent).clamp(0, products.length);
          final batchIndices = List<int>.generate(end - start, (i) => start + i);

          final downloadedNames = await Future.wait(
            batchIndices.map(
              (idx) => _downloadProductToDir(
                products[idx],
                stagingDir,
                syncToken: syncToken,
              ),
            ),
          );

          for (var i = 0; i < batchIndices.length; i++) {
            stagedFilenames[batchIndices[i]] = downloadedNames[i];
          }
        }

        // Phase 2: Delete ALL previously stored product images in local storage.
        _deleteAllImageFiles(dir);

        // Phase 3: Move every freshly downloaded image from staging into `dir`
        // and build the enriched product list with the new local paths.
        final pathByProductId = <int, String?>{};
        final enriched = List<ProductModel>.generate(products.length, (i) {
          return products[i];
        });

        for (var i = 0; i < products.length; i++) {
          final product = products[i];
          final filename = stagedFilenames[i];
          String? finalPath;

          if (filename != null) {
            final stagedFile = File(p.normalize(p.join(stagingDir.path, filename)));
            final destPath = p.normalize(p.join(dir.path, filename));
            if (stagedFile.existsSync()) {
              final moved = _moveFileSync(stagedFile, destPath);
              if (moved) {
                finalPath = destPath;
              }
            }
          }

          pathByProductId[product.id] = finalPath;
          enriched[i] = _withLocalPath(product, finalPath);
        }

        // Propagate fresh local paths into nested combo items as well.
        for (var i = 0; i < enriched.length; i++) {
          final product = enriched[i];
          if (product.comboItems.isEmpty) continue;
          final updatedComboItems = product.comboItems.map((item) {
            if (pathByProductId.containsKey(item.id)) {
              return _withLocalPath(item, pathByProductId[item.id]);
            }
            return item;
          }).toList(growable: false);
          enriched[i] = product.copyWith(comboItems: updatedComboItems);
        }

        return enriched;
      } finally {
        _safeDeleteDirectory(stagingDir);
      }
    });
  }

  /// Optimized catalog image synchronization:
  ///
  /// Downloads images ONLY for newly added products, products whose image URL
  /// actually changed, or products whose local file is missing on disk.
  ///
  /// - **Unchanged products**: keeps existing local Android storage file untouched
  ///   with ZERO network requests.
  /// - **Updated product image**: downloads the new image first, then deletes
  ///   ONLY that product's older local image file.
  /// - **Deleted products / removed images**: deletes ONLY those products' old
  ///   local image files from Android storage.
  Future<List<ProductModel>> syncIncrementalImages(
    List<ProductModel> products, {
    Map<int, ProductModel> existingById = const {},
  }) {
    return _runExclusive(() async {
      final dir = await _imagesDir();
      _cleanupStaleStagingDirs(dir);

      if (products.isEmpty) {
        _deleteAllImageFiles(dir);
        return const <ProductModel>[];
      }

      final activeIds = <int>{for (final prod in products) prod.id};

      // 1. Remove local image files for products that no longer exist on server.
      _deleteOrphanedProductImages(dir, activeIds);

      // 2. For each product, reuse valid local image when unchanged; download
      //    ONLY new, image-changed, or missing images in bounded batches.
      final pathByProductId = <int, String?>{};
      final enriched = List<ProductModel>.generate(
        products.length,
        (i) => products[i],
      );

      for (var start = 0; start < products.length; start += _maxConcurrent) {
        final end = (start + _maxConcurrent).clamp(0, products.length);
        final batchIndices = List<int>.generate(end - start, (i) => start + i);

        final processed = await Future.wait(
          batchIndices.map((idx) async {
            final product = products[idx];
            final existing = existingById[product.id];
            final prevKey = canonicalImageKey(
              existing?.imageUrl ?? existing?.resolvedImageUrl,
            );
            final nextKey = canonicalImageKey(
              product.imageUrl ?? product.resolvedImageUrl,
            );
            final remoteUrl = product.resolvedImageUrl?.trim();
            final prevPath = existing?.localImagePath;

            // Case A: No image configured (or image removed) → delete old file.
            if (remoteUrl == null || remoteUrl.isEmpty || nextKey == null) {
              _deleteProductImagesInternal(dir, product.id, extraPath: prevPath);
              return _withLocalPath(product, null);
            }

            // Case B: Image URL is unchanged and existing local file is valid →
            // reuse directly with ZERO network request.
            if (prevKey == nextKey &&
                prevPath != null &&
                prevPath.isNotEmpty) {
              final existingFile = File(prevPath);
              if (existingFile.existsSync() && existingFile.lengthSync() > 0) {
                return _withLocalPath(product, p.normalize(existingFile.path));
              }
            }

            // Case C: Even if SQLite row had no localImagePath (e.g., cold DB
            // recreate), check whether the exact image file already exists on
            // disk for this product + canonical URL hash → reuse with ZERO download.
            final diskMatch = getCachedLocalPath(product.id, remoteUrl);
            if (diskMatch != null && diskMatch.isNotEmpty) {
              final diskFile = File(diskMatch);
              if (diskFile.existsSync() && diskFile.lengthSync() > 0) {
                // Clean up any stale older image files for this product.
                _deleteProductImagesInternal(
                  dir,
                  product.id,
                  keepFilename: p.basename(diskFile.path),
                );
                return _withLocalPath(product, p.normalize(diskFile.path));
              }
            }

            // Case D: New product with image, updated image URL, or missing file
            // → download ONLY this product's image and delete its older image.
            final syncToken = _nextSyncToken();
            final newFilename = await _downloadProductToDir(
              product,
              dir,
              syncToken: syncToken,
            );
            final newPath = newFilename != null
                ? p.normalize(p.join(dir.path, newFilename))
                : null;

            _deleteProductImagesInternal(
              dir,
              product.id,
              keepFilename: newFilename,
              extraPath: prevPath != null && p.normalize(prevPath) != newPath
                  ? prevPath
                  : null,
            );

            return _withLocalPath(product, newPath);
          }),
        );

        for (var i = 0; i < batchIndices.length; i++) {
          final updated = processed[i];
          enriched[batchIndices[i]] = updated;
          pathByProductId[updated.id] = updated.localImagePath;
        }
      }

      // Propagate local image paths into nested combo items as well.
      for (var i = 0; i < enriched.length; i++) {
        final product = enriched[i];
        if (product.comboItems.isEmpty) continue;
        final updatedComboItems = product.comboItems.map((item) {
          if (pathByProductId.containsKey(item.id)) {
            return _withLocalPath(item, pathByProductId[item.id]);
          }
          return item;
        }).toList(growable: false);
        enriched[i] = product.copyWith(comboItems: updatedComboItems);
      }

      return enriched;
    });
  }

  /// Alias for [syncIncrementalImages] so callers never re-download unchanged
  /// product images unnecessarily.
  Future<List<ProductModel>> syncImages(
    List<ProductModel> products, {
    Map<int, ProductModel> existingById = const {},
  }) =>
      syncIncrementalImages(products, existingById: existingById);

  /// Incremental image synchronization for changed products ONLY:
  ///
  /// - **New products**: downloads their image (if any) into local storage.
  /// - **Updated products**:
  ///   - If the canonical image key is unchanged and the existing local file is
  ///     still valid on disk, reuses `existing.localImagePath` with ZERO download!
  ///   - If the image URL changed, downloads the new image first and deletes
  ///     the old image file from Android storage.
  ///   - If the image URL was cleared, deletes the old image file and sets
  ///     `localImagePath: null`.
  /// - **Deleted products**: deletes their local image files from Android storage
  ///   and evicts them from Flutter's image cache.
  /// - **Unchanged products**: completely untouched!
  Future<List<ProductModel>> syncDeltaImages({
    required List<ProductModel> upsertedProducts,
    required List<int> deletedProductIds,
    required Map<int, ProductModel> existingById,
  }) {
    return _runExclusive(() async {
      final dir = await _imagesDir();

      // 1. Delete local images for all deleted products.
      for (final deletedId in deletedProductIds) {
        final prevPath = existingById[deletedId]?.localImagePath;
        _deleteProductImagesInternal(dir, deletedId, extraPath: prevPath);
      }

      if (upsertedProducts.isEmpty) {
        return const <ProductModel>[];
      }

      // 2. Process ONLY newly added or modified products in bounded batches.
      final results = List<ProductModel>.generate(
        upsertedProducts.length,
        (i) => upsertedProducts[i],
      );

      for (var start = 0; start < upsertedProducts.length; start += _maxConcurrent) {
        final end = (start + _maxConcurrent).clamp(0, upsertedProducts.length);
        final batchIndices = List<int>.generate(end - start, (i) => start + i);

        final processed = await Future.wait(
          batchIndices.map((idx) async {
            final product = upsertedProducts[idx];
            final existing = existingById[product.id];
            final prevKey = canonicalImageKey(
              existing?.imageUrl ?? existing?.resolvedImageUrl,
            );
            final nextKey = canonicalImageKey(
              product.imageUrl ?? product.resolvedImageUrl,
            );
            final nextUrl = product.resolvedImageUrl?.trim();
            final prevPath = existing?.localImagePath;

            // Case A: Product has no image (or image was removed).
            if (nextUrl == null || nextUrl.isEmpty || nextKey == null) {
              _deleteProductImagesInternal(dir, product.id, extraPath: prevPath);
              return _withLocalPath(product, null);
            }

            // Case B: Updated product whose image did NOT change and whose
            // existing local file is still intact → skip download completely!
            if (prevKey == nextKey &&
                prevPath != null &&
                prevPath.isNotEmpty) {
              final existingFile = File(prevPath);
              if (existingFile.existsSync() && existingFile.lengthSync() > 0) {
                return _withLocalPath(product, p.normalize(existingFile.path));
              }
            }

            // Case C: Check if an exact matching file already exists on disk.
            final diskMatch = getCachedLocalPath(product.id, nextUrl);
            if (diskMatch != null && diskMatch.isNotEmpty) {
              final diskFile = File(diskMatch);
              if (diskFile.existsSync() && diskFile.lengthSync() > 0) {
                _deleteProductImagesInternal(
                  dir,
                  product.id,
                  keepFilename: p.basename(diskFile.path),
                );
                return _withLocalPath(product, p.normalize(diskFile.path));
              }
            }

            // Case D: New product with image, updated image URL, or missing file
            // → download new image first, then delete any older image for this id.
            final syncToken = _nextSyncToken();
            final newFilename = await _downloadProductToDir(
              product,
              dir,
              syncToken: syncToken,
            );
            final newPath = newFilename != null
                ? p.normalize(p.join(dir.path, newFilename))
                : null;

            _deleteProductImagesInternal(
              dir,
              product.id,
              keepFilename: newFilename,
              extraPath: prevPath != null && p.normalize(prevPath) != newPath
                  ? prevPath
                  : null,
            );

            return _withLocalPath(product, newPath);
          }),
        );

        for (var i = 0; i < batchIndices.length; i++) {
          results[batchIndices[i]] = processed[i];
        }
      }

      return results;
    });
  }

  /// Synchronizes a single product's image after an Inventory add/edit or
  /// real-time `product.updated` socket event.
  ///
  /// • If the product has no image URL: deletes any old local image for this
  ///   product and returns [product] with `localImagePath: null`.
  /// • If the canonical image URL is unchanged and a valid local file already
  ///   exists on disk: reuses that file directly with ZERO network request.
  /// • Otherwise: downloads the latest image to a fresh filename first, deletes
  ///   ALL previous local images for this product from Android storage, and
  ///   returns [product] with the new local path.
  Future<ProductModel> syncSingleProductImage(
    ProductModel product, {
    String? previousLocalPath,
    String? previousImageUrl,
  }) {
    return _runExclusive(() async {
      final dir = await _imagesDir();
      final remoteUrl = product.resolvedImageUrl?.trim();
      final nextKey = canonicalImageKey(product.imageUrl ?? remoteUrl);

      // Image removed or absent → delete any old image from local storage.
      if (remoteUrl == null || remoteUrl.isEmpty || nextKey == null) {
        _deleteProductImagesInternal(
          dir,
          product.id,
          extraPath: previousLocalPath,
        );
        return _withLocalPath(product, null);
      }

      // Reuse existing local file if canonical URL is unchanged and file is valid.
      final prevKey = canonicalImageKey(previousImageUrl);
      if (prevKey != null &&
          prevKey == nextKey &&
          previousLocalPath != null &&
          previousLocalPath.isNotEmpty) {
        final existingFile = File(previousLocalPath);
        if (existingFile.existsSync() && existingFile.lengthSync() > 0) {
          return _withLocalPath(product, p.normalize(existingFile.path));
        }
      }

      // Also reuse an exact matching file already on disk for this product + URL.
      final diskMatch = getCachedLocalPath(product.id, remoteUrl);
      if (diskMatch != null && diskMatch.isNotEmpty) {
        final diskFile = File(diskMatch);
        if (diskFile.existsSync() && diskFile.lengthSync() > 0) {
          _deleteProductImagesInternal(
            dir,
            product.id,
            keepFilename: p.basename(diskFile.path),
          );
          return _withLocalPath(product, p.normalize(diskFile.path));
        }
      }

      // Download the new image first into a unique filename so the old image
      // stays readable while the download is in flight.
      final syncToken = _nextSyncToken();
      final newFilename = await _downloadProductToDir(
        product,
        dir,
        syncToken: syncToken,
      );

      final newPath = newFilename != null
          ? p.normalize(p.join(dir.path, newFilename))
          : null;

      // Always delete all older images for this product (keep only `newPath`).
      _deleteProductImagesInternal(
        dir,
        product.id,
        keepFilename: newFilename,
        extraPath: previousLocalPath != null &&
                p.normalize(previousLocalPath) != newPath
            ? previousLocalPath
            : null,
      );

      return _withLocalPath(product, newPath);
    });
  }

  /// Deletes the local image file(s) for a single product, if any exist, and
  /// evicts them from Flutter's in-memory image cache.
  Future<void> deleteLocalImage(int productId, {String? extraPath}) {
    return _runExclusive(() async {
      final dir = await _imagesDir();
      _deleteProductImagesInternal(dir, productId, extraPath: extraPath);
    });
  }

  /// Deletes ALL cached product images and temporary staging directories from
  /// local storage, and evicts deleted files from Flutter's image cache.
  Future<void> clearAllImages() {
    return _runExclusive(() async {
      final dir = await _imagesDir();
      _deleteAllImageFiles(dir);
      _cleanupStaleStagingDirs(dir);
    });
  }

  // ── Internals ──────────────────────────────────────────────

  /// Runs [action] exclusively so overlapping sync/update/delete calls cannot
  /// corrupt the image directory, without adding extra microtask turns when idle.
  Future<T> _runExclusive<T>(Future<T> Function() action) async {
    final prev = _activeOp;
    final completer = Completer<void>();
    _activeOp = completer.future;
    if (prev != null) {
      await prev;
    }
    try {
      return await action();
    } finally {
      if (identical(_activeOp, completer.future)) {
        _activeOp = null;
      }
      completer.complete();
    }
  }

  static String _nextSyncToken() {
    _tokenCounter++;
    return '${DateTime.now().microsecondsSinceEpoch}_$_tokenCounter';
  }

  /// Resolves the directory where images are stored, creating it if needed.
  Future<Directory> _imagesDir() async {
    if (_cachedImagesDirPath != null) {
      final dir = Directory(_cachedImagesDirPath!);
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      return dir;
    }

    // In unit/widget tests without path_provider mocks, use systemTemp directly.
    if (Platform.environment.containsKey('FLUTTER_TEST') ||
        _isTestBindingActive()) {
      final fallback = Directory(
        p.normalize(p.join(Directory.systemTemp.path, 'pos_product_images')),
      );
      if (!fallback.existsSync()) {
        fallback.createSync(recursive: true);
      }
      _cachedImagesDirPath = fallback.path;
      return fallback;
    }

    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory(p.normalize(p.join(base.path, 'product_images')));
      if (!dir.existsSync()) {
        dir.createSync(recursive: true);
      }
      _cachedImagesDirPath = dir.path;
      return dir;
    } catch (e) {
      debugPrint('ImageSync: getApplicationSupportDirectory unavailable: $e');
      final fallback = Directory(
        p.normalize(p.join(Directory.systemTemp.path, 'pos_product_images')),
      );
      if (!fallback.existsSync()) {
        fallback.createSync(recursive: true);
      }
      _cachedImagesDirPath = fallback.path;
      return fallback;
    }
  }

  static bool _isTestBindingActive() {
    try {
      return WidgetsBinding.instance.runtimeType.toString().contains('Test');
    } catch (_) {
      return false;
    }
  }

  /// Downloads [product]'s remote image into [targetDir] and returns the saved
  /// filename, or null when the product has no image or the download fails.
  Future<String?> _downloadProductToDir(
    ProductModel product,
    Directory targetDir, {
    required String syncToken,
  }) async {
    final remoteUrl = product.resolvedImageUrl?.trim();
    if (remoteUrl == null || remoteUrl.isEmpty) return null;

    final uri = Uri.tryParse(remoteUrl);
    if (uri == null || !uri.hasScheme) {
      debugPrint('ImageSync: invalid image URL for product ${product.id}: $remoteUrl');
      return null;
    }

    final urlHash = _hashUrl(canonicalImageKey(remoteUrl) ?? remoteUrl);

    // Try up to 2 attempts to tolerate brief mobile/tunnel hiccups.
    for (var attempt = 1; attempt <= 2; attempt++) {
      try {
        final response = await client
            .get(uri, headers: AppConstants.apiHeaders)
            .timeout(_downloadTimeout);

        if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
          final contentType =
              (response.headers['content-type'] ?? '').toLowerCase();
          // Guard against HTML/JSON error pages (e.g. ngrok interstitials or
          // server fallback pages returned with HTTP 200).
          if (contentType.contains('text/html') ||
              contentType.contains('application/json') ||
              contentType.contains('text/plain')) {
            debugPrint(
              'ImageSync: rejected non-image response ($contentType) '
              'for product ${product.id}',
            );
            return null;
          }

          final ext = _extensionFromContentType(contentType) ??
              _extensionFromUrl(remoteUrl);
          final filename = 'product_${product.id}_${syncToken}_$urlHash$ext';
          final file = File(p.normalize(p.join(targetDir.path, filename)));
          file.writeAsBytesSync(response.bodyBytes, flush: true);
          return filename;
        }

        debugPrint(
          'ImageSync: download failed for product ${product.id} '
          '(status ${response.statusCode}, attempt $attempt)',
        );
        // Do not retry permanent 4xx errors like 404.
        if (response.statusCode >= 400 && response.statusCode < 500) {
          return null;
        }
      } catch (e) {
        debugPrint(
          'ImageSync: error downloading image for product ${product.id} '
          '(attempt $attempt): $e',
        );
      }

      if (attempt < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }

    return null;
  }

  /// Deletes cached local images whose product ID is not in [activeProductIds].
  void _deleteOrphanedProductImages(Directory dir, Set<int> activeProductIds) {
    try {
      if (!dir.existsSync()) return;
      final idPattern = RegExp(r'^product_(\d+)_');
      final entities = dir.listSync();
      for (final entity in entities) {
        if (entity is File) {
          final name = p.basename(entity.path);
          final match = idPattern.firstMatch(name);
          if (match == null) continue;
          final pid = int.tryParse(match.group(1) ?? '');
          if (pid != null && !activeProductIds.contains(pid)) {
            _deleteFileAndEvict(entity);
            debugPrint('ImageSync: deleted orphaned image $name for removed product $pid');
          }
        }
      }
    } catch (e) {
      debugPrint('ImageSync: failed to prune orphaned images: $e');
    }
  }

  /// Deletes all product image files stored directly inside [dir].
  void _deleteAllImageFiles(Directory dir) {
    try {
      if (!dir.existsSync()) return;
      final entities = dir.listSync();
      for (final entity in entities) {
        if (entity is File) {
          final name = p.basename(entity.path);
          if (name.startsWith('product_')) {
            _deleteFileAndEvict(entity);
          }
        }
      }
    } catch (e) {
      debugPrint('ImageSync: failed to clear cached images: $e');
    }
  }

  /// Deletes all local image files for [productId] inside [dir], optionally
  /// keeping [keepFilename] and also deleting [extraPath] if provided.
  void _deleteProductImagesInternal(
    Directory dir,
    int productId, {
    String? keepFilename,
    String? extraPath,
  }) {
    try {
      if (dir.existsSync()) {
        final prefix = 'product_${productId}_';
        final entities = dir.listSync();
        for (final entity in entities) {
          if (entity is File) {
            final name = p.basename(entity.path);
            if (name.startsWith(prefix) && name != keepFilename) {
              _deleteFileAndEvict(entity);
              debugPrint('ImageSync: deleted old image $name for product $productId');
            }
          }
        }
      }

      if (extraPath != null && extraPath.isNotEmpty) {
        final extraFile = File(p.normalize(extraPath));
        if (extraFile.existsSync()) {
          _deleteFileAndEvict(extraFile);
        }
      }
    } catch (e) {
      debugPrint('ImageSync: could not delete image for product $productId: $e');
    }
  }

  /// Deletes a file on disk and evicts its [FileImage] from Flutter's cache.
  void _deleteFileAndEvict(File file) {
    try {
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (e) {
      debugPrint('ImageSync: failed to delete ${file.path}: $e');
    }
    _evictFromFlutterImageCache(file);
  }

  /// Moves [source] to [destPath], falling back to copy + delete if rename
  /// fails across mount points or file locks.
  bool _moveFileSync(File source, String destPath) {
    try {
      source.renameSync(destPath);
      return true;
    } catch (_) {
      try {
        source.copySync(destPath);
        if (source.existsSync()) {
          source.deleteSync();
        }
        return true;
      } catch (e) {
        debugPrint('ImageSync: failed to move staged image to $destPath: $e');
        return false;
      }
    }
  }

  /// Removes any `.staging_*` directories left behind by interrupted syncs.
  void _cleanupStaleStagingDirs(Directory dir) {
    try {
      if (!dir.existsSync()) return;
      final entities = dir.listSync();
      for (final entity in entities) {
        if (entity is Directory &&
            p.basename(entity.path).startsWith(_stagingPrefix)) {
          _safeDeleteDirectory(entity);
        }
      }
    } catch (_) {}
  }

  void _safeDeleteDirectory(Directory dir) {
    try {
      if (dir.existsSync()) {
        dir.deleteSync(recursive: true);
      }
    } catch (_) {}
  }

  /// Evicts [file] from Flutter's global [ImageCache] when a binding exists.
  static void _evictFromFlutterImageCache(File file) {
    try {
      PaintingBinding.instance.imageCache.evict(FileImage(file));
    } catch (_) {
      // Safe no-op in pure Dart unit tests without a Flutter binding.
    }
  }

  /// Returns a short, stable hash of [url] safe for use in filenames.
  static String _hashUrl(String url) {
    final bytes = utf8.encode(url);
    final digest = md5.convert(bytes);
    // First 8 hex chars is 4 bytes — more than enough to distinguish URLs.
    return digest.toString().substring(0, 8);
  }

  /// Infers a file extension from an HTTP `Content-Type` header.
  static String? _extensionFromContentType(String contentType) {
    if (contentType.contains('image/png')) return '.png';
    if (contentType.contains('image/webp')) return '.webp';
    if (contentType.contains('image/gif')) return '.gif';
    if (contentType.contains('image/bmp')) return '.bmp';
    if (contentType.contains('image/jfif')) return '.jfif';
    if (contentType.contains('image/jpeg') || contentType.contains('image/jpg')) {
      return '.jpg';
    }
    return null;
  }

  /// Extracts a file extension from [url], defaulting to `.jpg`.
  static String _extensionFromUrl(String url) {
    try {
      final path = Uri.parse(url).path;
      final ext = p.extension(path).toLowerCase();
      const valid = {'.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.jfif'};
      return valid.contains(ext) ? ext : '.jpg';
    } catch (_) {
      return '.jpg';
    }
  }

  /// Returns [product] with [localImagePath] replaced by [path].
  ///
  /// Uses toJson/fromJson so null paths clear the field explicitly and no
  /// field is missed when the model grows.
  static ProductModel _withLocalPath(ProductModel product, String? path) {
    return ProductModel.fromJson({
      ...product.toJson(),
      'local_image_path': path,
    });
  }
}
