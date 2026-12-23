import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import '../models/business_module_config.dart';
import '../services/location_service.dart';

/// Daily state for the License Expiration Reminder popup stored in SQLite.
///
/// Strictly maintains a single record (`id = 1`) with [reminderDate]
/// (`YYYY-MM-DD`) and [popupCount] (`0` or `1`). Does not duplicate the license
/// expiration date; reads it from `business_details` instead.
class LicenseReminderRecord {
  final int id;
  final String reminderDate;
  final int popupCount;

  const LicenseReminderRecord({
    required this.id,
    required this.reminderDate,
    required this.popupCount,
  });

  factory LicenseReminderRecord.fromMap(Map<String, dynamic> map) {
    return LicenseReminderRecord(
      id: (map['id'] as num?)?.toInt() ?? 1,
      reminderDate: (map['reminder_date'] ?? '').toString(),
      popupCount: (map['popup_count'] as num?)?.toInt() ?? 0,
    );
  }
}

/// SQLite storage for business details and effective POS module configurations.
///
/// Persists the business details locally so that when a POS user logs in or operates offline,
/// the saved module configuration is instantly retrieved from SQLite.
class BusinessDetailsSqlite {
  BusinessDetailsSqlite._();
  static final BusinessDetailsSqlite instance = BusinessDetailsSqlite._();

  Database? _db;
  bool _opened = false;

  static const String _fileName = 'pos_business_details.db';
  static const int _schemaVersion = 8;
  static const String _reminderTable = 'license_expiration_reminder';

  static int _effectiveLocationId(int? locationId) {
    if (locationId != null && locationId >= 0) return locationId;
    return LocationService.instance.currentLocationId ?? 0;
  }

  static String _memKey(String businessId, int locationId) =>
      '${businessId.trim()}:$locationId';

  /// Temporary directory override for unit and integration testing.
  @visibleForTesting
  static String? directoryOverride;

  /// Force in-memory mode without opening native SQLite during tests.
  @visibleForTesting
  static bool inMemoryOnly = false;

  /// In-memory cache used as a fallback if the database cannot be opened or on Web.
  final Map<String, BusinessModuleConfig> _memoryFallback = {};
  LicenseReminderRecord? _reminderFallback;

  bool get isPersistent => _db != null;

  /// Opens the SQLite database connection.
  Future<void> open() async {
    if (_opened && _db != null) return;
    _opened = true;

    if (kIsWeb || inMemoryOnly) return;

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
      debugPrint('BusinessDetailsSqlite open failed, running with in-memory fallback: $e');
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
      CREATE TABLE IF NOT EXISTS business_details (
        business_id TEXT NOT NULL,
        location_id INTEGER NOT NULL DEFAULT 0,
        company_name TEXT,
        industry TEXT,
        owner_name TEXT,
        email TEXT,
        phone TEXT,
        status TEXT,
        address TEXT,
        addr_line1 TEXT,
        addr_line2 TEXT,
        logo_path TEXT,
        logo_url TEXT,
        module_dine_in INTEGER NOT NULL DEFAULT 0,
        module_quick_sale INTEGER NOT NULL DEFAULT 1,
        module_analytics_dashboard INTEGER NOT NULL DEFAULT 0,
        module_printers INTEGER NOT NULL DEFAULT 0,
        module_barcode INTEGER NOT NULL DEFAULT 0,
        module_email_configuration INTEGER NOT NULL DEFAULT 0,
        module_stock_management INTEGER NOT NULL DEFAULT 0,
        module_smart_ordering INTEGER NOT NULL DEFAULT 0,
        module_sales_commission INTEGER NOT NULL DEFAULT 0,
        module_product_tax INTEGER NOT NULL DEFAULT 0,
        module_location_map INTEGER NOT NULL DEFAULT 0,
        module_online_mode INTEGER NOT NULL DEFAULT 1,
        module_food_delivery INTEGER NOT NULL DEFAULT 1,
        expiration_date TEXT,
        license_days_remaining INTEGER,
        is_license_expired INTEGER NOT NULL DEFAULT 0,
        updated_at TEXT NOT NULL,
        PRIMARY KEY (business_id, location_id)
      )
    ''');
    await _createReminderTable(db);
  }

  static Future<void> _createReminderTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $_reminderTable (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        reminder_date TEXT NOT NULL,
        popup_count INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  static Future<void> _ensureColumns(Database db) async {
    try {
      await _createReminderTable(db);
      final info = await db.rawQuery('PRAGMA table_info(business_details)');
      final columns = info.map((r) => r['name']?.toString()).toSet();
      final needed = [
        'address',
        'addr_line1',
        'addr_line2',
        'logo_path',
        'logo_url',
      ];
      for (final col in needed) {
        if (!columns.contains(col)) {
          await db.execute('ALTER TABLE business_details ADD COLUMN $col TEXT');
        }
      }
      if (!columns.contains('module_smart_ordering')) {
        await db.execute('ALTER TABLE business_details ADD COLUMN module_smart_ordering INTEGER NOT NULL DEFAULT 0');
      }
      if (!columns.contains('module_sales_commission')) {
        await db.execute('ALTER TABLE business_details ADD COLUMN module_sales_commission INTEGER NOT NULL DEFAULT 0');
      }
      if (!columns.contains('module_product_tax')) {
        await db.execute('ALTER TABLE business_details ADD COLUMN module_product_tax INTEGER NOT NULL DEFAULT 0');
      }
      if (!columns.contains('module_location_map')) {
        await db.execute('ALTER TABLE business_details ADD COLUMN module_location_map INTEGER NOT NULL DEFAULT 0');
      }
      if (!columns.contains('module_online_mode')) {
        await db.execute('ALTER TABLE business_details ADD COLUMN module_online_mode INTEGER NOT NULL DEFAULT 1');
      }
      if (!columns.contains('module_food_delivery')) {
        await db.execute('ALTER TABLE business_details ADD COLUMN module_food_delivery INTEGER NOT NULL DEFAULT 1');
      }
      if (!columns.contains('expiration_date')) {
        await db.execute('ALTER TABLE business_details ADD COLUMN expiration_date TEXT');
      }
      if (!columns.contains('license_days_remaining')) {
        await db.execute('ALTER TABLE business_details ADD COLUMN license_days_remaining INTEGER');
      }
      if (!columns.contains('is_license_expired')) {
        await db.execute('ALTER TABLE business_details ADD COLUMN is_license_expired INTEGER NOT NULL DEFAULT 0');
      }
      if (!columns.contains('location_id')) {
        await _migrateToCompositePrimaryKey(db);
      }
    } catch (e) {
      debugPrint('BusinessDetailsSqlite migration warning: $e');
    }
  }

  static Future<void> _migrateToCompositePrimaryKey(Database db) async {
    await db.transaction((txn) async {
      await txn.execute('''
        CREATE TABLE IF NOT EXISTS business_details_v5 (
          business_id TEXT NOT NULL,
          location_id INTEGER NOT NULL DEFAULT 0,
          company_name TEXT,
          industry TEXT,
          owner_name TEXT,
          email TEXT,
          phone TEXT,
          status TEXT,
          address TEXT,
          addr_line1 TEXT,
          addr_line2 TEXT,
          logo_path TEXT,
          logo_url TEXT,
          module_dine_in INTEGER NOT NULL DEFAULT 0,
          module_quick_sale INTEGER NOT NULL DEFAULT 1,
          module_analytics_dashboard INTEGER NOT NULL DEFAULT 0,
          module_printers INTEGER NOT NULL DEFAULT 0,
          module_barcode INTEGER NOT NULL DEFAULT 0,
          module_email_configuration INTEGER NOT NULL DEFAULT 0,
          module_stock_management INTEGER NOT NULL DEFAULT 0,
          module_smart_ordering INTEGER NOT NULL DEFAULT 0,
          module_sales_commission INTEGER NOT NULL DEFAULT 0,
          module_product_tax INTEGER NOT NULL DEFAULT 0,
          module_location_map INTEGER NOT NULL DEFAULT 0,
          module_online_mode INTEGER NOT NULL DEFAULT 1,
          module_food_delivery INTEGER NOT NULL DEFAULT 1,
          expiration_date TEXT,
          license_days_remaining INTEGER,
          is_license_expired INTEGER NOT NULL DEFAULT 0,
          updated_at TEXT NOT NULL,
          PRIMARY KEY (business_id, location_id)
        )
      ''');
      await txn.execute('''
        INSERT OR REPLACE INTO business_details_v5 (
          business_id, location_id, company_name, industry, owner_name, email,
          phone, status, address, addr_line1, addr_line2, logo_path, logo_url,
          module_dine_in, module_quick_sale, module_analytics_dashboard,
          module_printers, module_barcode, module_email_configuration,
          module_stock_management, module_smart_ordering, module_sales_commission,
          expiration_date, license_days_remaining, is_license_expired, updated_at
        )
        SELECT
          business_id, 0, company_name, industry, owner_name, email,
          phone, status, address, addr_line1, addr_line2, logo_path, logo_url,
          module_dine_in, module_quick_sale, module_analytics_dashboard,
          module_printers, module_barcode, module_email_configuration,
          module_stock_management, module_smart_ordering, module_sales_commission,
          expiration_date, license_days_remaining, is_license_expired, updated_at
        FROM business_details
      ''');
      await txn.execute('DROP TABLE business_details');
      await txn.execute('ALTER TABLE business_details_v5 RENAME TO business_details');
    });
  }

  /// Retrieves the most recently updated business details from SQLite.
  Future<BusinessModuleConfig?> getLatestBusinessDetails() async {
    await open();
    if (_db != null) {
      try {
        final rows = await _db!.query(
          'business_details',
          orderBy: 'updated_at DESC',
          limit: 1,
        );
        if (rows.isNotEmpty) {
          final config = BusinessModuleConfig.fromMap(rows.first);
          _memoryFallback[_memKey(config.businessId, config.locationId)] = config;
          return config;
        }
      } catch (e) {
        debugPrint('Error querying latest business_details from SQLite: $e');
      }
    }
    if (_memoryFallback.isNotEmpty) {
      return _memoryFallback.values.last;
    }
    return null;
  }

  /// Retrieves saved business details and module configuration for `(businessId, locationId)`.
  Future<BusinessModuleConfig?> getBusinessDetails(
    String businessId, {
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    final key = _memKey(businessId, locId);
    await open();
    if (_db != null) {
      try {
        final rows = await _db!.query(
          'business_details',
          where: 'business_id = ? AND location_id = ?',
          whereArgs: [businessId, locId],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          final config = BusinessModuleConfig.fromMap(rows.first);
          _memoryFallback[key] = config;
          return config;
        }
      } catch (e) {
        debugPrint('Error querying business_details from SQLite: $e');
      }
    }
    return _memoryFallback[key];
  }

  /// Inserts or replaces business details and module configuration in SQLite.
  Future<void> upsertBusinessDetails(
    BusinessModuleConfig config, {
    int? locationId,
  }) async {
    if (config.businessId.trim().isEmpty) return;
    final locId = locationId ?? (config.locationId > 0 ? config.locationId : _effectiveLocationId(null));
    final scoped = config.locationId == locId ? config : config.copyWith(locationId: locId);
    await open();
    _memoryFallback[_memKey(scoped.businessId, locId)] = scoped;

    if (_db != null) {
      try {
        await _db!.insert(
          'business_details',
          scoped.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } catch (e) {
        debugPrint('Error inserting business_details into SQLite: $e');
      }
    }
  }

  /// Clears stored business details for a given business ID (optionally scoped to [locationId]).
  Future<void> clearBusinessDetails(String businessId, {int? locationId}) async {
    await open();
    if (locationId != null && locationId >= 0) {
      _memoryFallback.remove(_memKey(businessId, locationId));
    } else {
      _memoryFallback.removeWhere((k, v) => v.businessId == businessId);
    }
    if (_db != null) {
      try {
        if (locationId != null && locationId >= 0) {
          await _db!.delete(
            'business_details',
            where: 'business_id = ? AND location_id = ?',
            whereArgs: [businessId, locationId],
          );
        } else {
          await _db!.delete(
            'business_details',
            where: 'business_id = ?',
            whereArgs: [businessId],
          );
        }
      } catch (e) {
        debugPrint('Error deleting business_details from SQLite: $e');
      }
    }
  }

  /// Drops business_details entries belonging to other businesses or branches
  /// while retaining the business-level fallback row (`location_id = 0`).
  Future<void> retainOnly(String businessId, {int? locationId}) async {
    final locId = _effectiveLocationId(locationId);
    await open();
    final keepKey = _memKey(businessId, locId);
    final keepBaseKey = _memKey(businessId, 0);
    _memoryFallback.removeWhere((k, _) => k != keepKey && k != keepBaseKey);
    if (_db != null) {
      try {
        await _db!.delete(
          'business_details',
          where: 'business_id != ? OR (location_id != ? AND location_id != 0)',
          whereArgs: [businessId, locId],
        );
      } catch (e) {
        debugPrint('Error pruning business_details from SQLite: $e');
      }
    }
  }

  /// Clears all rows in the database (for testing or full reset).
  Future<void> clearAll() async {
    await open();
    _memoryFallback.clear();
    if (_db != null) {
      try {
        await _db!.delete('business_details');
      } catch (e) {
        debugPrint('Error clearing all business_details: $e');
      }
    }
  }

  /// Retrieves the single daily license expiration reminder row (`id = 1`).
  Future<LicenseReminderRecord?> getLicenseReminder() async {
    await open();
    if (_db != null) {
      try {
        final rows = await _db!.query(
          _reminderTable,
          where: 'id = ?',
          whereArgs: [1],
          limit: 1,
        );
        if (rows.isEmpty) return null;
        final record = LicenseReminderRecord.fromMap(rows.first);
        _reminderFallback = record;
        return record;
      } catch (e) {
        debugPrint('Error reading $_reminderTable from SQLite: $e');
      }
    }
    return _reminderFallback;
  }

  /// Inserts or updates the single license expiration reminder row (`id = 1`).
  Future<LicenseReminderRecord> upsertLicenseReminder({
    required String reminderDate,
    required int popupCount,
  }) async {
    final normalizedCount = popupCount == 1 ? 1 : 0;
    final record = LicenseReminderRecord(
      id: 1,
      reminderDate: reminderDate,
      popupCount: normalizedCount,
    );
    await open();
    _reminderFallback = record;
    if (_db != null) {
      try {
        await _db!.insert(
          _reminderTable,
          {
            'id': 1,
            'reminder_date': reminderDate,
            'popup_count': normalizedCount,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      } catch (e) {
        debugPrint('Error writing $_reminderTable to SQLite: $e');
      }
    }
    return record;
  }

  /// Clears the reminder table row (for unit/widget testing).
  @visibleForTesting
  Future<void> clearLicenseReminderForTesting() async {
    await open();
    _reminderFallback = null;
    if (_db != null) {
      await _db!.delete(_reminderTable);
    }
  }

  /// Returns column names of `license_expiration_reminder` (for schema tests).
  @visibleForTesting
  Future<List<String>> getLicenseReminderColumnsForTesting() async {
    await open();
    if (_db == null) return const ['id', 'reminder_date', 'popup_count'];
    final info = await _db!.rawQuery('PRAGMA table_info($_reminderTable)');
    return info.map((r) => (r['name'] ?? '').toString()).toList();
  }

  /// Returns all raw rows of `license_expiration_reminder` (for single-row tests).
  @visibleForTesting
  Future<List<Map<String, Object?>>> getRawLicenseReminderRowsForTesting() async {
    await open();
    if (_db == null) {
      if (_reminderFallback == null) return const [];
      return [
        {
          'id': _reminderFallback!.id,
          'reminder_date': _reminderFallback!.reminderDate,
          'popup_count': _reminderFallback!.popupCount,
        },
      ];
    }
    return _db!.query(_reminderTable);
  }

  /// Closes database handle (useful in tests before directory cleanup).
  @visibleForTesting
  Future<void> closeForTesting() async {
    if (_db != null) {
      await _db!.close();
      _db = null;
      _opened = false;
    }
    _memoryFallback.clear();
    _reminderFallback = null;
  }
}
