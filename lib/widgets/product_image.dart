import 'dart:io';

import 'package:flutter/material.dart';

import '../models/product_model.dart';
import '../services/image_sync_service.dart';
import '../state/product_catalog.dart';

// ══════════════════════════════════════════════════════
//  LOCAL PRODUCT IMAGE WIDGETS
//
//  Displays product images strictly from local Android/desktop storage.
//  NEVER falls back to Image.network or triggers automatic background image
//  downloads during login / POS rendering.
//
//  1. Check product.localImagePath on disk -> Image.file.
//  2. Check getCachedLocalPath (product ID + URL hash) -> Image.file.
//  3. Otherwise shows fallback until the user triggers a manual header Refresh
//     or product sync.
// ══════════════════════════════════════════════════════

class ProductImage extends StatefulWidget {
  final ProductModel product;
  final BoxFit fit;
  final Widget fallback;
  final BorderRadius? borderRadius;

  const ProductImage({
    super.key,
    required this.product,
    this.fit = BoxFit.cover,
    required this.fallback,
    this.borderRadius,
  });

  @override
  State<ProductImage> createState() => _ProductImageState();
}

class _ProductImageState extends State<ProductImage> {
  String? _resolvedLocalPath;

  @override
  void initState() {
    super.initState();
    _resolveOrCacheLocally();
  }

  @override
  void didUpdateWidget(covariant ProductImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.product.id != widget.product.id ||
        oldWidget.product.imageUrl != widget.product.imageUrl ||
        oldWidget.product.localImagePath != widget.product.localImagePath) {
      _resolvedLocalPath = null;
      _resolveOrCacheLocally();
    }
  }

  void _resolveOrCacheLocally() {
    final product = widget.product;
    final remoteUrl = product.resolvedImageUrl;

    // If the product has no image URL configured, always render fallback
    // (prevents displaying deleted/stale images from outdated local paths).
    if (remoteUrl == null || remoteUrl.isEmpty) {
      _resolvedLocalPath = null;
      return;
    }

    // Fast path: direct valid local file path
    final directPath = product.localImagePath;
    if (directPath != null && directPath.isNotEmpty) {
      final file = File(directPath);
      if (file.existsSync() && file.lengthSync() > 0) {
        _resolvedLocalPath = directPath;
        return;
      }
    }

    // Disk cache check by product ID + canonical URL hash (local storage only)
    final cached = ImageSyncService.getCachedLocalPath(product.id, remoteUrl);
    if (cached != null && cached.isNotEmpty) {
      final file = File(cached);
      if (file.existsSync() && file.lengthSync() > 0) {
        _resolvedLocalPath = cached;
        ProductCatalog.instance.attachLocalImagePath(product.id, cached);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_resolvedLocalPath != null) {
      final file = File(_resolvedLocalPath!);
      if (file.existsSync() && file.lengthSync() > 0) {
        return _clip(
          Image.file(
            file,
            key: ValueKey(_resolvedLocalPath),
            fit: widget.fit,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => widget.fallback,
          ),
        );
      }
    }

    return widget.fallback;
  }

  Widget _clip(Widget child) {
    final radius = widget.borderRadius;
    if (radius == null) return child;
    return ClipRRect(borderRadius: radius, child: child);
  }
}

/// Standalone cached image widget for views with only an image URL (e.g. Dashboard
/// top products, Product Analysis thumbnails). Strictly loads from local storage.
class CachedUrlImage extends StatefulWidget {
  final String? imageUrl;
  final BoxFit fit;
  final Widget fallback;
  final BorderRadius? borderRadius;
  final bool allowNetworkDownload;

  const CachedUrlImage({
    super.key,
    required this.imageUrl,
    this.fit = BoxFit.cover,
    required this.fallback,
    this.borderRadius,
    this.allowNetworkDownload = false,
  });

  @override
  State<CachedUrlImage> createState() => _CachedUrlImageState();
}

class _CachedUrlImageState extends State<CachedUrlImage> {
  String? _resolvedLocalPath;
  bool _downloadInitiated = false;

  @override
  void initState() {
    super.initState();
    _resolveOrCache();
  }

  @override
  void didUpdateWidget(covariant CachedUrlImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl ||
        oldWidget.allowNetworkDownload != widget.allowNetworkDownload) {
      _resolvedLocalPath = null;
      _downloadInitiated = false;
      _resolveOrCache();
    }
  }

  void _resolveOrCache() {
    final url = widget.imageUrl?.trim();
    if (url == null || url.isEmpty) return;

    final cached = ImageSyncService.getCachedLocalPathByUrl(url);
    if (cached != null && cached.isNotEmpty) {
      final file = File(cached);
      if (file.existsSync() && file.lengthSync() > 0) {
        _resolvedLocalPath = cached;
        return;
      }
    }

    if (widget.allowNetworkDownload && !_downloadInitiated) {
      _downloadInitiated = true;
      ImageSyncService.instance.ensureCachedByUrl(url).then((savedPath) {
        if (mounted && savedPath != null && savedPath.isNotEmpty) {
          setState(() {
            _resolvedLocalPath = savedPath;
          });
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_resolvedLocalPath != null) {
      final file = File(_resolvedLocalPath!);
      if (file.existsSync() && file.lengthSync() > 0) {
        return _clip(
          Image.file(
            file,
            key: ValueKey(_resolvedLocalPath),
            fit: widget.fit,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => widget.fallback,
          ),
        );
      }
    }

    return widget.fallback;
  }

  Widget _clip(Widget child) {
    final radius = widget.borderRadius;
    if (radius == null) return child;
    return ClipRRect(borderRadius: radius, child: child);
  }
}
