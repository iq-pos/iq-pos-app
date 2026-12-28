import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import '../models/business_module_config.dart';
import '../models/user_model.dart';

/// Authenticated user record persisted locally in SQLite for fast switching
/// and session validation on launch / logout.
///
/// Mirrors the reference MySQL `pos_dbs.users` schema without ever persisting a
/// plaintext password — validation relies on the server-issued [sessionToken].
class StoredUserRecord {
  final UserModel user;
  final String sessionToken;
  final String renewalStatus;
  final String? renewalDate;
  final String? updatedAt;
  final String? lastLoginAt;
  final String? offlineCredentialHash;
  final String? offlineSalt;
  final String? lastOnlineAuthAt;
  final bool isActive;
  final BusinessModuleConfig? moduleConfig;

  const StoredUserRecord({
    required this.user,
    required this.sessionToken,
    this.renewalStatus = 'None',
    this.renewalDate,
    this.updatedAt,
    this.lastLoginAt,
    this.offlineCredentialHash,
    this.offlineSalt,
    this.lastOnlineAuthAt,
    this.isActive = false,
    this.moduleConfig,
  });

  StoredUserRecord copyWith({
    UserModel? user,
    String? sessionToken,
    String? renewalStatus,
    String? renewalDate,
    String? updatedAt,
    String? lastLoginAt,
    String? offlineCredentialHash,
    String? offlineSalt,
    String? lastOnlineAuthAt,
    bool? isActive,
    BusinessModuleConfig? moduleConfig,
  }) {
    return StoredUserRecord(
      user: user ?? this.user,
      sessionToken: sessionToken ?? this.sessionToken,
      renewalStatus: renewalStatus ?? this.renewalStatus,
      renewalDate: renewalDate ?? this.renewalDate,
      updatedAt: updatedAt ?? this.updatedAt,
      lastLoginAt: lastLoginAt ?? this.lastLoginAt,
      offlineCredentialHash: offlineCredentialHash ?? this.offlineCredentialHash,
      offlineSalt: offlineSalt ?? this.offlineSalt,
      lastOnlineAuthAt: lastOnlineAuthAt ?? this.lastOnlineAuthAt,
      isActive: isActive ?? this.isActive,
      moduleConfig: moduleConfig ?? this.moduleConfig,
    );
  }

  factory StoredUserRecord.fromRow(Map<String, dynamic> row) {
    final rawActive = row['is_active'];
    final isActive =
        rawActive == 1 || rawActive == true || rawActive?.toString() == '1';
    return StoredUserRecord(
      user: UserModel.fromJson(row),
      sessionToken: row['session_token']?.toString() ?? '',
      renewalStatus: row['renewal_status']?.toString() ?? 'None',
      renewalDate: row['renewal_date']?.toString(),
      updatedAt: row['updated_at']?.toString(),
      lastLoginAt: row['last_login_at']?.toString(),
      offlineCredentialHash: row['offline_credential_hash']?.toString(),
      offlineSalt: row['offline_salt']?.toString(),
      lastOnlineAuthAt: row['last_online_auth_at']?.toString(),
      isActive: isActive,
      moduleConfig: BusinessModuleConfig.fromApi(businessData: row),
    );
  }
}

/// Local SQLite store for authenticated POS users (`pos_users.db` → `users`).
///
/// Each user is keyed by their unique backend `id` (`INTEGER PRIMARY KEY`),
/// preventing duplicate entries while keeping previously stored users intact
/// whenever additional accounts sign in on the same terminal.
class UserSqlite {
  UserSqlite._();
  static final UserSqlite instance = UserSqlite._();

  Database? _db;
  bool _opened = false;

  static const String _fileName = 'pos_users.db';
  static const String tableName = 'users';
  static const int _schemaVersion = 3;

  /// Temporary directory override for persistent unit/integration tests.
  @visibleForTesting
  static String? directoryOverride;

  /// Forces in-memory storage without opening native SQLite during widget tests.
  @visibleForTesting
  static bool inMemoryOnly = false;

  /// Fallback store when SQLite is unavailable (Web or in-memory test mode).
  final Map<int, StoredUserRecord> _memoryFallback = {};

  bool get isPersistent => _db != null;

  /// Opens `pos_users.db` and creates the `users` table if absent.
  Future<void> open() async {
    if (_opened && _db != null) return;
    _opened = true;

    final runningInTestWithoutOverride =
        !kIsWeb &&
        Platform.environment.containsKey('FLUTTER_TEST') &&
        directoryOverride == null;
    if (kIsWeb || inMemoryOnly || runningInTestWithoutOverride) return;

    try {
      final factory = _databaseFactory();
      if (factory == null) return;

      final directory =
          directoryOverride ?? (await getApplicationSupportDirectory()).path;
      final path = p.join(directory, _fileName);

      _db = await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: _schemaVersion,
          onCreate: (db, version) => _createSchema(db),
          onOpen: (db) => _ensureColumns(db),
          onUpgrade: (db, oldVersion, newVersion) => _ensureColumns(db),
        ),
      );
    } catch (e) {
      _db = null;
      debugPrint(
        'UserSqlite open failed, running with in-memory fallback: $e',
      );
    }
  }

  static ffi.DatabaseFactory? _databaseFactory() {
    if (kIsWeb) return null;
    if (Platform.isAndroid || Platform.isIOS) return databaseFactory;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      ffi.sqfliteFfiInit();
      return ffi.databaseFactoryFfi;
    }
    return null;
  }

  static Future<void> _createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableName (
        id INTEGER PRIMARY KEY,
        business_id TEXT NOT NULL,
        company_name TEXT,
        username TEXT NOT NULL,
        email TEXT NOT NULL,
        phone TEXT,
        industry TEXT,
        role TEXT NOT NULL DEFAULT 'Staff',
        created_at TEXT,
        status TEXT NOT NULL DEFAULT 'Active',
        updated_at TEXT,
        customer_id TEXT,
        owner_name TEXT,
        expiration_date TEXT,
        renewal_status TEXT NOT NULL DEFAULT 'None',
        license_days_remaining INTEGER,
        address TEXT,
        addr_line1 TEXT,
        addr_line2 TEXT,
        logo_path TEXT,
        renewal_date TEXT,
        module_dine_in INTEGER NOT NULL DEFAULT 0,
        module_quick_sale INTEGER NOT NULL DEFAULT 1,
        module_analytics_dashboard INTEGER NOT NULL DEFAULT 0,
        module_printers INTEGER NOT NULL DEFAULT 0,
        module_barcode INTEGER NOT NULL DEFAULT 0,
        module_email_configuration INTEGER NOT NULL DEFAULT 0,
        module_stock_management INTEGER NOT NULL DEFAULT 0,
        module_smart_ordering INTEGER NOT NULL DEFAULT 0,
        module_sales_commission INTEGER NOT NULL DEFAULT 0,
        session_token TEXT,
        last_login_at TEXT,
        offline_credential_hash TEXT,
        offline_salt TEXT,
        last_online_auth_at TEXT,
        is_active INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  static Future<void> _ensureColumns(Database db) async {
    try {
      await _createSchema(db);
      final info = await db.rawQuery('PRAGMA table_info($tableName)');
      final columns = info.map((r) => r['name']?.toString()).toSet();
      const extraTextCols = [
        'session_token',
        'last_login_at',
        'renewal_date',
        'offline_credential_hash',
        'offline_salt',
        'last_online_auth_at',
      ];
      for (final col in extraTextCols) {
        if (!columns.contains(col)) {
          await db.execute('ALTER TABLE $tableName ADD COLUMN $col TEXT');
        }
      }
      if (!columns.contains('module_sales_commission')) {
        await db.execute(
          'ALTER TABLE $tableName ADD COLUMN module_sales_commission INTEGER NOT NULL DEFAULT 0',
        );
      }
      if (!columns.contains('is_active')) {
        await db.execute(
          'ALTER TABLE $tableName ADD COLUMN is_active INTEGER NOT NULL DEFAULT 0',
        );
      }
    } catch (e) {
      debugPrint('UserSqlite migration warning: $e');
    }
  }

  static bool _parseIsActive(dynamic raw) =>
      raw == 1 || raw == true || raw?.toString() == '1';

  static String _generateSalt() {
    final rng = math.Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes);
  }

  static String _hashSecret(String salt, String secret) {
    final bytes = utf8.encode('$salt:${secret.trim()}');
    return sha256.convert(bytes).toString();
  }

  /// Inserts or updates a successfully authenticated user keyed by unique [UserModel.id].
  /// Preserves previously saved offline credential hashes unless [offlineSecret] is passed.
  Future<void> upsertUser(
    UserModel user, {
    required String sessionToken,
    Map<String, dynamic>? rawUserJson,
    bool? isActive,
    String? offlineSecret,
  }) async {
    final cleanToken = sessionToken.trim();
    if (user.id <= 0 || cleanToken.isEmpty) return;

    await open();
    final nowIso = DateTime.now().toIso8601String();

    String? existingHash = _memoryFallback[user.id]?.offlineCredentialHash;
    String? existingSalt = _memoryFallback[user.id]?.offlineSalt;
    Map<String, Object?>? existingRow;
    bool effectiveIsActive;
    if (_db != null) {
      final existing = await _db!.query(
        tableName,
        where: 'id = ?',
        whereArgs: [user.id],
        limit: 1,
      );
      if (existing.isNotEmpty) {
        existingRow = existing.first;
        existingHash ??= existingRow['offline_credential_hash']?.toString();
        existingSalt ??= existingRow['offline_salt']?.toString();
      }
      effectiveIsActive = isActive ??
          (existingRow != null
              ? _parseIsActive(existingRow['is_active'])
              : (_memoryFallback[user.id]?.isActive ?? false));
    } else {
      effectiveIsActive =
          isActive ?? (_memoryFallback[user.id]?.isActive ?? false);
    }

    final existingMod = _memoryFallback[user.id]?.moduleConfig;
    int resolveModuleInt(String key, bool? memVal, {required int fallback}) {
      if (rawUserJson != null && rawUserJson.containsKey(key)) {
        return _boolToInt(rawUserJson[key], fallback: fallback);
      }
      if (existingRow != null && existingRow[key] != null) {
        return _boolToInt(existingRow[key], fallback: fallback);
      }
      if (memVal != null) {
        return memVal ? 1 : 0;
      }
      return fallback;
    }

    String? finalHash = existingHash;
    String? finalSalt = existingSalt;
    if (offlineSecret != null && offlineSecret.trim().isNotEmpty) {
      finalSalt = _generateSalt();
      finalHash = _hashSecret(finalSalt, offlineSecret);
    }

    final existingRenewalStatus = existingRow?['renewal_status']?.toString() ??
        _memoryFallback[user.id]?.renewalStatus;
    final existingRenewalDate = existingRow?['renewal_date']?.toString() ??
        _memoryFallback[user.id]?.renewalDate;
    final existingUpdatedAt = existingRow?['updated_at']?.toString() ??
        _memoryFallback[user.id]?.updatedAt;

    final row = <String, Object?>{
      'id': user.id,
      'business_id': user.businessId,
      'company_name': user.companyName,
      'username': user.username,
      'email': user.email,
      'phone': user.phone,
      'industry': user.industry,
      'role': user.role,
      'created_at': user.createdAt,
      'status': user.status,
      'updated_at':
          rawUserJson?['updated_at']?.toString() ?? existingUpdatedAt ?? nowIso,
      'customer_id': user.customerId,
      'owner_name': user.ownerName,
      'expiration_date': user.expirationDate,
      'renewal_status': rawUserJson?['renewal_status']?.toString() ??
          existingRenewalStatus ??
          'None',
      'license_days_remaining': user.licenseDaysRemaining,
      'address': user.address,
      'addr_line1': user.addrLine1,
      'addr_line2': user.addrLine2,
      'logo_path': user.logoPath,
      'renewal_date':
          rawUserJson?['renewal_date']?.toString() ?? existingRenewalDate,
      'module_dine_in': resolveModuleInt(
        'module_dine_in',
        existingMod?.moduleDineIn,
        fallback: 0,
      ),
      'module_quick_sale': resolveModuleInt(
        'module_quick_sale',
        existingMod?.moduleQuickSale,
        fallback: 1,
      ),
      'module_analytics_dashboard': resolveModuleInt(
        'module_analytics_dashboard',
        existingMod?.moduleAnalyticsDashboard,
        fallback: 0,
      ),
      'module_printers': resolveModuleInt(
        'module_printers',
        existingMod?.modulePrinters,
        fallback: 0,
      ),
      'module_barcode': resolveModuleInt(
        'module_barcode',
        existingMod?.moduleBarcode,
        fallback: 0,
      ),
      'module_email_configuration': resolveModuleInt(
        'module_email_configuration',
        existingMod?.moduleEmailConfiguration,
        fallback: 0,
      ),
      'module_stock_management': resolveModuleInt(
        'module_stock_management',
        existingMod?.moduleStockManagement,
        fallback: 0,
      ),
      'module_smart_ordering': resolveModuleInt(
        'module_smart_ordering',
        existingMod?.moduleSmartOrdering,
        fallback: 0,
      ),
      'module_sales_commission': resolveModuleInt(
        'module_sales_commission',
        existingMod?.moduleSalesCommission,
        fallback: 0,
      ),
      'session_token': cleanToken,
      'last_login_at': nowIso,
      'offline_credential_hash': finalHash,
      'offline_salt': finalSalt,
      'last_online_auth_at': nowIso,
      'is_active': effectiveIsActive ? 1 : 0,
    };

    final record = StoredUserRecord(
      user: user,
      sessionToken: cleanToken,
      renewalStatus: row['renewal_status'] as String,
      renewalDate: row['renewal_date'] as String?,
      updatedAt: row['updated_at'] as String?,
      lastLoginAt: nowIso,
      offlineCredentialHash: finalHash,
      offlineSalt: finalSalt,
      lastOnlineAuthAt: nowIso,
      isActive: effectiveIsActive,
      moduleConfig: BusinessModuleConfig.fromApi(businessData: row),
    );
    _memoryFallback[user.id] = record;

    if (_db != null) {
      await _db!.insert(
        tableName,
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  /// Verifies a password/PIN secret offline against the stored salted SHA-256 hash.
  Future<bool> verifyOfflineCredential(int userId, String secret) async {
    final record = await getUserById(userId);
    if (record == null) return false;
    final salt = record.offlineSalt ?? '';
    final hash = record.offlineCredentialHash ?? '';
    if (salt.isEmpty || hash.isEmpty) return false;
    return _hashSecret(salt, secret) == hash;
  }

  /// Marks [userId] as the sole active user (`is_active = 1`) and deactivates
  /// all other stored users (`is_active = 0`).
  Future<void> setActiveUser(int userId) async {
    await open();
    if (userId <= 0) return;

    for (final entry in _memoryFallback.entries.toList()) {
      _memoryFallback[entry.key] = entry.value.copyWith(
        isActive: entry.key == userId,
      );
    }

    if (_db != null) {
      try {
        await _db!.transaction((txn) async {
          await txn.update(tableName, {'is_active': 0});
          await txn.update(
            tableName,
            {'is_active': 1},
            where: 'id = ?',
            whereArgs: [userId],
          );
        });
      } catch (e) {
        debugPrint('Error setting active user $userId in SQLite: $e');
      }
    }
  }

  /// Marks all stored users as inactive (`is_active = 0`), e.g. on logout.
  Future<void> deactivateAllUsers() async {
    await open();
    for (final entry in _memoryFallback.entries.toList()) {
      _memoryFallback[entry.key] = entry.value.copyWith(isActive: false);
    }
    if (_db != null) {
      try {
        await _db!.update(tableName, {'is_active': 0});
      } catch (e) {
        debugPrint('Error deactivating stored users in SQLite: $e');
      }
    }
  }

  /// Returns the currently active user (`is_active = 1`), if one exists.
  Future<StoredUserRecord?> getActiveUser() async {
    await open();
    if (_db != null) {
      try {
        final rows = await _db!.query(
          tableName,
          where: 'is_active = 1',
          orderBy: "COALESCE(last_login_at, '') DESC, id DESC",
          limit: 1,
        );
        if (rows.isNotEmpty) {
          final record = StoredUserRecord.fromRow(rows.first);
          _memoryFallback[record.user.id] = record;
          return record;
        }
        return null;
      } catch (e) {
        debugPrint('Error reading active user from SQLite: $e');
      }
    }

    final active = _memoryFallback.values.where((r) => r.isActive).toList();
    if (active.isEmpty) return null;
    active.sort((a, b) => (b.lastLoginAt ?? '').compareTo(a.lastLoginAt ?? ''));
    return active.first;
  }

  static int _boolToInt(dynamic raw, {required int fallback}) {
    if (raw == null) return fallback;
    if (raw is bool) return raw ? 1 : 0;
    if (raw is num) return raw.toInt() == 1 ? 1 : 0;
    final text = raw.toString().trim().toLowerCase();
    if (text == 'true' || text == '1') return 1;
    if (text == 'false' || text == '0') return 0;
    return fallback;
  }

  /// Returns all locally stored users ordered by most recent sign-in first.
  Future<List<StoredUserRecord>> getAllUsers() async {
    await open();
    if (_db != null) {
      try {
        final rows = await _db!.query(
          tableName,
          orderBy: "COALESCE(last_login_at, '') DESC, username ASC",
        );
        final list = rows.map(StoredUserRecord.fromRow).toList();
        _memoryFallback
          ..clear()
          ..addEntries(list.map((r) => MapEntry(r.user.id, r)));
        return list;
      } catch (e) {
        debugPrint('Error reading stored users from SQLite: $e');
      }
    }

    final list = _memoryFallback.values.toList();
    list.sort((a, b) {
      final timeCmp = (b.lastLoginAt ?? '').compareTo(a.lastLoginAt ?? '');
      if (timeCmp != 0) return timeCmp;
      return a.user.username.compareTo(b.user.username);
    });
    return list;
  }

  Future<StoredUserRecord?> getUserById(int userId) async {
    await open();
    if (_db != null) {
      try {
        final rows = await _db!.query(
          tableName,
          where: 'id = ?',
          whereArgs: [userId],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          final record = StoredUserRecord.fromRow(rows.first);
          _memoryFallback[userId] = record;
          return record;
        }
        return null;
      } catch (e) {
        debugPrint('Error fetching stored user $userId from SQLite: $e');
      }
    }
    return _memoryFallback[userId];
  }

  Future<bool> hasUsers() async {
    await open();
    if (_db != null) {
      try {
        final rows =
            await _db!.rawQuery('SELECT COUNT(*) AS cnt FROM $tableName');
        final count = (rows.first['cnt'] as num?)?.toInt() ?? 0;
        return count > 0;
      } catch (e) {
        debugPrint('Error counting stored users in SQLite: $e');
      }
    }
    return _memoryFallback.isNotEmpty;
  }

  /// Removes only [userId] from the local SQLite `users` table.
  Future<void> deleteUserById(int userId) async {
    await open();
    _memoryFallback.remove(userId);
    if (_db != null) {
      try {
        await _db!.delete(
          tableName,
          where: 'id = ?',
          whereArgs: [userId],
        );
      } catch (e) {
        debugPrint('Error deleting stored user $userId from SQLite: $e');
      }
    }
  }

  @visibleForTesting
  Future<void> resetForTests() async {
    _memoryFallback.clear();
    if (_db != null) {
      try {
        await _db!.close();
      } catch (_) {}
      _db = null;
    }
    _opened = false;
  }
}
