import 'floor_table_cache.dart';

/// Returns the in-memory fallback on platforms with no SQLite.
///
/// The real implementation lives in `floor_table_cache_sqlite.dart`, chosen
/// by the conditional import in `floor_table_repository.dart`. This file is
/// what the web build links instead — no `dart:io`, no `dart:ffi`, nothing
/// that a browser cannot compile.
FloorTableCache createFloorTableCache() => InMemoryFloorTableCache();
