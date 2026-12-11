import 'product_cache.dart';

// ══════════════════════════════════════════════════════
//  PRODUCT CACHE — PLATFORMS WITHOUT SQLITE
//
//  Chosen by the conditional import in `product_repository.dart` for builds
//  with no `dart:io` — which today means web. It exists so that the SQLite
//  implementation, and the `dart:io` and FFI it pulls in with it, is never
//  compiled into a browser bundle.
//
//  What is lost here is persistence across a reload, and nothing else: the
//  catalogue is still loaded once and shared, so moving between Quick Sale and
//  Dine-In still issues no request. Only a cold start pays for the download.
// ══════════════════════════════════════════════════════

ProductCache createProductCache() => InMemoryProductCache();
