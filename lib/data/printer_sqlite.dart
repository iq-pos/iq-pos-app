import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import '../models/printer_settings_model.dart';
import '../services/location_service.dart';

/// SQLite storage for LAN printers only.
///
/// Per specification:
/// - LAN printer report-printing configuration is stored in the local SQLite `printers` table
///   under the `print_reports INTEGER NOT NULL DEFAULT 0` column.
/// - USB printer configurations are NOT stored in SQLite, and use SharedPreferences only.
class PrinterSqlite {
  PrinterSqlite._();
  static final PrinterSqlite instance = PrinterSqlite._();

  Database? _db;
  bool _opened = false;

  static const String _fileName = 'pos_printers.db';
  static const int _schemaVersion = 1;

  /// Temporary directory override for tests.
  @visibleForTesting
  static String? directoryOverride;

  /// When true, keeps SQLite operations strictly in-memory so FakeAsync widget
  /// tests do not block on platform/isolate channels when seeding LAN printers.
  @visibleForTesting
  static bool useInMemoryOnlyForTests = false;

  /// In-memory cache fallback for environments without SQLite (e.g. web or mocked unit tests).
  final Map<int, int> _inMemoryLanReports = {};

  bool get isPersistent => _db != null;

  /// Opens the SQLite database connection and ensures schema & migrations.
  Future<void> open() async {
    if (_opened && _db != null) return;
    _opened = true;

    if (kIsWeb || useInMemoryOnlyForTests) return;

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
          onOpen: (db) => _ensureSchemaMigration(db),
        ),
      );
    } catch (e) {
      _db = null;
      debugPrint('PrinterSqlite open failed, running with in-memory fallback: $e');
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
      CREATE TABLE IF NOT EXISTS printers (
        id INTEGER PRIMARY KEY,
        business_id TEXT,
        location_id INTEGER NOT NULL DEFAULT 0,
        printer_name TEXT NOT NULL,
        connection_type TEXT NOT NULL DEFAULT 'lan',
        ip_address TEXT,
        port INTEGER DEFAULT 9100,
        paper_size TEXT DEFAULT 'mm80',
        is_enabled INTEGER DEFAULT 1,
        is_default INTEGER DEFAULT 0,
        order_receipt_enabled INTEGER DEFAULT 1,
        kitchen_receipt_enabled INTEGER DEFAULT 1,
        print_reports INTEGER NOT NULL DEFAULT 0,
        store_logo_path TEXT,
        addr_line1 TEXT,
        addr_line2 TEXT,
        addr_line3 TEXT,
        addr_line4 TEXT,
        phone_number TEXT,
        business_name TEXT,
        printer_group_id INTEGER,
        printer_group_ids TEXT,
        created_at TEXT,
        updated_at TEXT
      )
    ''');
  }

  static Future<void> _ensureSchemaMigration(Database db) async {
    try {
      final info = await db.rawQuery('PRAGMA table_info(printers)');
      final columns = info.map((r) => r['name']?.toString()).toSet();
      if (!columns.contains('print_reports')) {
        await db.execute(
          'ALTER TABLE printers ADD COLUMN print_reports INTEGER NOT NULL DEFAULT 0',
        );
      }
      if (!columns.contains('printer_group_ids')) {
        await db.execute(
          'ALTER TABLE printers ADD COLUMN printer_group_ids TEXT',
        );
      }
      if (!columns.contains('location_id')) {
        await db.execute(
          'ALTER TABLE printers ADD COLUMN location_id INTEGER NOT NULL DEFAULT 0',
        );
      }
    } catch (e) {
      debugPrint('PrinterSqlite schema migration warning: $e');
    }
  }

  static int _effectiveLocationId(int? locationId) {
    if (locationId != null && locationId >= 0) return locationId;
    return LocationService.instance.currentLocationId ?? 0;
  }

  /// Inserts or updates a LAN printer.
  ///
  /// IMPORTANT: Refuses USB printers to prevent storing USB printer configuration in SQLite.
  Future<void> saveLanPrinter(
    PrinterSettings printer, {
    String? businessId,
    int? locationId,
  }) async {
    if (printer.connectionType != 'lan') {
      // Per spec: Do not store USB printer report-printing configuration in the database.
      return;
    }

    final locId = _effectiveLocationId(locationId);
    _inMemoryLanReports[printer.id] = printer.printReports ? 1 : 0;
    await open();
    if (_db != null) {
      final now = DateTime.now().toIso8601String();
      final groupIds = printer.effectivePrinterGroupIds;
      await _db!.insert(
        'printers',
        {
          'id': printer.id,
          'business_id': businessId ?? '',
          'location_id': locId,
          'printer_name': printer.printerName,
          'connection_type': 'lan',
          'ip_address': printer.ipAddress,
          'port': printer.port ?? 9100,
          'paper_size': printer.paperSize,
          'is_enabled': printer.isEnabled ? 1 : 0,
          'is_default': printer.isDefault ? 1 : 0,
          'order_receipt_enabled': printer.orderReceiptEnabled ? 1 : 0,
          'kitchen_receipt_enabled': printer.kitchenReceiptEnabled ? 1 : 0,
          'print_reports': printer.printReports ? 1 : 0,
          'store_logo_path': printer.storeLogoPath,
          'addr_line1': printer.addrLine1,
          'addr_line2': printer.addrLine2,
          'addr_line3': printer.addrLine3,
          'addr_line4': printer.addrLine4,
          'phone_number': printer.phoneNumber,
          'business_name': printer.businessName,
          'printer_group_id': groupIds.isNotEmpty ? groupIds.first : printer.printerGroupId,
          'printer_group_ids': groupIds.isNotEmpty ? jsonEncode(groupIds) : null,
          'created_at': now,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  /// Retrieves the `print_reports` setting (1 or 0) for a LAN printer from SQLite.
  Future<int?> getLanPrintReports(int id) async {
    await open();
    if (_db != null) {
      try {
        final rows = await _db!.query(
          'printers',
          columns: ['print_reports'],
          where: 'id = ? AND connection_type = ?',
          whereArgs: [id, 'lan'],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          final val = rows.first['print_reports'];
          if (val is int) {
            _inMemoryLanReports[id] = val;
            return val;
          }
        }
      } catch (e) {
        debugPrint('PrinterSqlite getLanPrintReports warning: $e');
      }
    }
    return _inMemoryLanReports[id];
  }

  /// Updates the `print_reports` toggle for a LAN printer in SQLite.
  Future<void> updateLanPrintReports(int id, int printReports) async {
    final cleanVal = printReports == 1 ? 1 : 0;
    _inMemoryLanReports[id] = cleanVal;
    await open();
    if (_db != null) {
      try {
        await _db!.update(
          'printers',
          {'print_reports': cleanVal, 'updated_at': DateTime.now().toIso8601String()},
          where: 'id = ? AND connection_type = ?',
          whereArgs: [id, 'lan'],
        );
      } catch (e) {
        debugPrint('PrinterSqlite updateLanPrintReports warning: $e');
      }
    }
  }

  /// Retrieves all LAN printer records from the local SQLite table.
  Future<List<Map<String, dynamic>>> getLanPrinters({
    String? businessId,
    int? locationId,
  }) async {
    final locId = _effectiveLocationId(locationId);
    await open();
    if (_db != null) {
      try {
        if (businessId != null && businessId.isNotEmpty) {
          if (locId > 0) {
            return await _db!.query(
              'printers',
              where: "connection_type = 'lan' AND business_id = ? AND location_id = ?",
              whereArgs: [businessId, locId],
              orderBy: 'is_default DESC, printer_name ASC',
            );
          }
          return await _db!.query(
            'printers',
            where: "connection_type = 'lan' AND business_id = ?",
            whereArgs: [businessId],
            orderBy: 'is_default DESC, printer_name ASC',
          );
        }
        if (locId > 0) {
          return await _db!.query(
            'printers',
            where: "connection_type = 'lan' AND location_id = ?",
            whereArgs: [locId],
            orderBy: 'is_default DESC, printer_name ASC',
          );
        }
        return await _db!.query(
          'printers',
          where: "connection_type = 'lan'",
          orderBy: 'is_default DESC, printer_name ASC',
        );
      } catch (e) {
        debugPrint('PrinterSqlite getLanPrinters warning: $e');
      }
    }
    return [];
  }

  /// Drops LAN printers belonging to any other business or location.
  Future<void> retainOnly(String businessId, {int? locationId}) async {
    final locId = _effectiveLocationId(locationId);
    _inMemoryLanReports.clear();
    await open();
    if (_db != null) {
      try {
        await _db!.delete(
          'printers',
          where: 'business_id != ? OR location_id != ?',
          whereArgs: [businessId, locId],
        );
      } catch (e) {
        debugPrint('PrinterSqlite retainOnly warning: $e');
      }
    }
  }

  /// Removes a LAN printer from the SQLite table.
  Future<void> deleteLanPrinter(int id) async {
    _inMemoryLanReports.remove(id);
    await open();
    if (_db != null) {
      try {
        await _db!.delete(
          'printers',
          where: 'id = ? AND connection_type = ?',
          whereArgs: [id, 'lan'],
        );
      } catch (e) {
        debugPrint('PrinterSqlite deleteLanPrinter warning: $e');
      }
    }
  }

  // ── Wi-Fi Printers (parallel helpers; LAN methods above stay untouched) ──

  final Map<int, int> _inMemoryWifiReports = {};

  /// Inserts or updates a Wi-Fi printer in the shared local SQLite `printers` table.
  Future<void> saveWifiPrinter(
    PrinterSettings printer, {
    String? businessId,
    int? locationId,
  }) async {
    if (printer.connectionType != 'wifi') return;

    final locId = _effectiveLocationId(locationId);
    _inMemoryWifiReports[printer.id] = printer.printReports ? 1 : 0;
    await open();
    if (_db != null) {
      final now = DateTime.now().toIso8601String();
      final groupIds = printer.effectivePrinterGroupIds;
      await _db!.insert(
        'printers',
        {
          'id': printer.id,
          'business_id': businessId ?? '',
          'location_id': locId,
          'printer_name': printer.printerName,
          'connection_type': 'wifi',
          'ip_address': printer.ipAddress,
          'port': printer.port ?? 9100,
          'paper_size': printer.paperSize,
          'is_enabled': printer.isEnabled ? 1 : 0,
          'is_default': printer.isDefault ? 1 : 0,
          'order_receipt_enabled': printer.orderReceiptEnabled ? 1 : 0,
          'kitchen_receipt_enabled': printer.kitchenReceiptEnabled ? 1 : 0,
          'print_reports': printer.printReports ? 1 : 0,
          'store_logo_path': printer.storeLogoPath,
          'addr_line1': printer.addrLine1,
          'addr_line2': printer.addrLine2,
          'addr_line3': printer.addrLine3,
          'addr_line4': printer.addrLine4,
          'phone_number': printer.phoneNumber,
          'business_name': printer.businessName,
          'printer_group_id':
              groupIds.isNotEmpty ? groupIds.first : printer.printerGroupId,
          'printer_group_ids': groupIds.isNotEmpty ? jsonEncode(groupIds) : null,
          'created_at': now,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
  }

  /// Retrieves the `print_reports` setting (1 or 0) for a Wi-Fi printer from SQLite.
  Future<int?> getWifiPrintReports(int id) async {
    await open();
    if (_db != null) {
      try {
        final rows = await _db!.query(
          'printers',
          columns: ['print_reports'],
          where: 'id = ? AND connection_type = ?',
          whereArgs: [id, 'wifi'],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          final val = rows.first['print_reports'];
          if (val is int) {
            _inMemoryWifiReports[id] = val;
            return val;
          }
        }
      } catch (e) {
        debugPrint('PrinterSqlite getWifiPrintReports warning: $e');
      }
    }
    return _inMemoryWifiReports[id];
  }

  /// Updates the `print_reports` toggle for a Wi-Fi printer in SQLite.
  Future<void> updateWifiPrintReports(int id, int printReports) async {
    final cleanVal = printReports == 1 ? 1 : 0;
    _inMemoryWifiReports[id] = cleanVal;
    await open();
    if (_db != null) {
      try {
        await _db!.update(
          'printers',
          {
            'print_reports': cleanVal,
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'id = ? AND connection_type = ?',
          whereArgs: [id, 'wifi'],
        );
      } catch (e) {
        debugPrint('PrinterSqlite updateWifiPrintReports warning: $e');
      }
    }
  }

  /// Removes a Wi-Fi printer from the SQLite table.
  Future<void> deleteWifiPrinter(int id) async {
    _inMemoryWifiReports.remove(id);
    await open();
    if (_db != null) {
      try {
        await _db!.delete(
          'printers',
          where: 'id = ? AND connection_type = ?',
          whereArgs: [id, 'wifi'],
        );
      } catch (e) {
        debugPrint('PrinterSqlite deleteWifiPrinter warning: $e');
      }
    }
  }

  /// Reset internal state for test suites.
  @visibleForTesting
  Future<void> resetForTests() async {
    _inMemoryLanReports.clear();
    _inMemoryWifiReports.clear();
    if (_db != null) {
      try {
        await _db!.close();
      } catch (_) {}
      _db = null;
    }
    _opened = false;
  }
}
