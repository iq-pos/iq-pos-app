import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;
import '../constants/app_constants.dart';
import '../models/floor_table_model.dart';
import '../state/floor_plan_state.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'business_module_service.dart';
import 'location_service.dart';
import 'printer_service.dart';
import 'terminal_service.dart';
import '../models/tax_model.dart';

/// Local terminal configuration controlling optional user, customer, and
/// Product Report display lines on receipts.
class OrderReceiptDisplaySettings {
  final bool showUserName;
  final bool showUserRole;
  final bool showCustomerName;
  final bool showProductWithModifier;
  final bool showProductTaxInSummary;
  final bool productWiseTaxPrint;

  const OrderReceiptDisplaySettings({
    this.showUserName = false,
    this.showUserRole = false,
    this.showCustomerName = false,
    this.showProductWithModifier = false,
    this.showProductTaxInSummary = false,
    this.productWiseTaxPrint = false,
  });

  /// User Role can only appear alongside User Name.
  bool get effectiveShowUserRole => showUserName && showUserRole;
  bool get effectiveShowProductTaxInSummary =>
      showProductTaxInSummary || productWiseTaxPrint;
}

/// Local terminal configuration for thermal product labels (`30×50 mm` /
/// `40×30 mm` USB label printers). Stored independently of Order/Kitchen receipts.
class LabelPrintingSettings {
  final bool showModifiers;
  final bool showModifierPrice;

  const LabelPrintingSettings({
    this.showModifiers = true,
    this.showModifierPrice = false,
  });
}

/// Local terminal configuration for thermal barcode labels.
/// Stored independently of Order/Kitchen receipts and Order product labels.
class BarcodeLabelPrintingSettings {
  final bool showProductPrice;

  const BarcodeLabelPrintingSettings({
    this.showProductPrice = false,
  });
}

class SettingsService {
  SettingsService._();
  static final SettingsService instance = SettingsService._();

  /// Overridable for tests; defaults to a plain client.
  @visibleForTesting
  http.Client client = http.Client();

  Future<String> _resolveBusinessId() async {
    return await AuthService.instance.getBusinessId() ?? '';
  }

  Future<Map<String, String>> _headers({bool isJson = false}) async {
    return await AuthService.instance.getAuthHeaders(isJson: isJson);
  }

  static const String prefTaxKey = 'configured_tax_percentage';
  static const String prefTaxesJsonKey = 'synced_taxes_json';
  static const String prefTaxGroupsJsonKey = 'synced_tax_groups_json';
  static const String prefActiveTaxGroupIdKey = 'synced_active_tax_group_id';
  static const String prefActiveTaxGroupJsonKey = 'synced_active_tax_group_json';
  static const String _sqliteTaxesKey = 'taxes_json';
  static const String _sqliteTaxGroupsKey = 'tax_groups_json';
  static const String _sqliteActiveTaxGroupIdKey = 'active_tax_group_id';
  static const String _sqliteActiveTaxGroupJsonKey = 'active_tax_group_json';
  static const String prefProductBasedTaxAllowedKey = 'configured_product_based_tax_allowed';
  static const String prefSyncedProductBasedTaxAllowedKey = 'synced_product_based_tax_allowed';
  static const String prefProductBasedTaxEnabledKey = 'configured_product_based_tax_enabled';
  static const String prefSyncedProductBasedTaxEnabledKey = 'synced_product_based_tax_enabled';
  static const String prefTaxModeKey = 'synced_tax_mode';
  static const String _sqliteProductTaxAllowedKey = 'product_based_tax_allowed';
  static const String _sqliteProductTaxEnabledKey = 'product_based_tax_enabled';
  static const String _sqliteTaxModeKey = 'tax_mode';

  final ValueNotifier<List<TaxItemModel>> taxesNotifier = ValueNotifier<List<TaxItemModel>>(const []);
  final ValueNotifier<List<TaxGroupModel>> taxGroupsNotifier = ValueNotifier<List<TaxGroupModel>>(const []);
  final ValueNotifier<TaxGroupModel?> activeTaxGroupNotifier = ValueNotifier<TaxGroupModel?>(null);
  final ValueNotifier<bool> productBasedTaxAllowedNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<bool> productBasedTaxEnabledNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<String> taxModeNotifier = ValueNotifier<String>('overall_tax_only');

  List<TaxItemModel> _cachedTaxes = const [];
  List<TaxGroupModel> _cachedTaxGroups = const [];
  TaxGroupModel? _cachedActiveTaxGroup;
  bool _cachedProductBasedTaxAllowed = false;
  bool _cachedProductBasedTaxEnabled = false;
  String _cachedTaxMode = 'overall_tax_only';
  Future<void>? _tablePrefsTail;
  List<TaxItemModel> get cachedTaxes => _cachedTaxes;
  List<TaxGroupModel> get cachedTaxGroups => _cachedTaxGroups;
  TaxGroupModel? get cachedActiveTaxGroup => _cachedActiveTaxGroup;
  bool get productBasedTaxAllowedSync => _cachedProductBasedTaxAllowed;
  bool get productBasedTaxEnabledSync =>
      _cachedProductBasedTaxAllowed && _cachedProductBasedTaxEnabled;
  String get taxModeSync => _cachedTaxMode;

  static String deriveTaxMode({
    TaxGroupModel? activeTaxGroup,
    bool productBasedTaxAllowed = false,
    bool productBasedTaxEnabled = false,
  }) {
    final hasGroup = activeTaxGroup != null &&
        activeTaxGroup.id > 0 &&
        activeTaxGroup.taxes.isNotEmpty;
    final pTaxOn = productBasedTaxAllowed && productBasedTaxEnabled;
    if (hasGroup && pTaxOn) return 'tax_group_with_product_tax';
    if (!hasGroup && pTaxOn) return 'overall_tax_with_product_tax';
    if (hasGroup) return 'tax_group_only';
    return 'overall_tax_only';
  }

  static String formatTaxModeLabel(String mode) {
    switch (mode) {
      case 'tax_group_with_product_tax':
        return 'Tax Group + Product-Based Tax';
      case 'overall_tax_with_product_tax':
        return 'Overall Tax + Product-Based Tax';
      case 'tax_group_only':
        return 'Tax Group Only';
      case 'overall_tax_only':
      default:
        return 'Overall Tax Only';
    }
  }
  static const String prefGridColumnsKey = 'configured_product_grid_columns';
  static const String prefShowProductImagesKey = 'configured_show_product_images';
  static const String prefOdsGridColumnsKey = 'configured_ods_card_grid_columns';
  static const String prefKdsGridColumnsKey = 'configured_kds_card_grid_columns';
  static const String prefKdsOrientationKey = 'configured_kds_orientation';
  static const String prefFloorPlanModeKey = 'configured_floor_plan_mode';
  static const String kFloorPlanModeFixed = 'fixed';
  static const String kFloorPlanModeMovable = 'movable';
  static const String prefDineInTableViewKey = 'configured_dine_in_table_view';
  static const String kDineInViewGrid = 'grid';
  static const String kDineInViewFloorPlan = 'floor_plan';

  // ── View Orders Configuration Keys ───────────────────────────────
  static const String prefViewOrdersModeKey = 'configured_view_orders_mode';
  static const String kViewOrdersModeIndividual = 'individual';
  static const String kViewOrdersModeCommon = 'common';
  String _cachedViewOrdersMode = kViewOrdersModeIndividual;
  String get cachedViewOrdersMode => _cachedViewOrdersMode;

  // ── Print Receipt Display Configuration Keys (Local Only) ────────
  static const String prefReceiptShowUserNameKey = 'configured_receipt_show_user_name';
  static const String prefReceiptShowUserRoleKey = 'configured_receipt_show_user_role';
  static const String prefReceiptShowCustomerNameKey =
      'configured_receipt_show_customer_name';
  static const String prefReceiptShowProductWithModifierKey =
      'configured_receipt_show_product_with_modifier';
  static const String prefReceiptShowProductTaxInSummaryKey =
      'configured_receipt_show_product_tax_in_summary';
  static const String prefReceiptProductWiseTaxPrintKey =
      'configured_receipt_product_wise_tax_print';

  // ── Label Printing & Barcode Label Printing Configuration Keys (Local Only) ─
  static const String prefLabelShowModifiersKey =
      'configured_label_show_modifiers';
  static const String prefLabelShowModifierPriceKey =
      'configured_label_show_modifier_price';
  static const String prefBarcodeLabelShowPriceKey =
      'configured_barcode_label_show_price';

  // ── Round-Off Configuration Keys ─────────────────────────────────
  static const String prefRoundOffEnabledKey = 'configured_round_off_enabled';
  static const String prefRoundOffTypeKey = 'configured_round_off_type';
  static const String prefRoundOffValueKey = 'configured_round_off_value';
  static const String prefSyncedRoundOffEnabledKey = 'synced_round_off_enabled';
  static const String prefSyncedRoundOffTypeKey = 'synced_round_off_type';
  static const String prefSyncedRoundOffValueKey = 'synced_round_off_value';

  static const String kRoundOffTypeUp = 'Round Up';
  static const String kRoundOffTypeDown = 'Round Down';

  // ── Customer Points Configuration Keys ──────────────────────────
  static const String prefPointsValueKey = 'configured_points_value';
  static const String prefPointsMinOrderAmountKey =
      'configured_points_min_order_amount';
  static const String prefPointsRedeemAmountKey =
      'configured_points_redeem_amount';
  static const String prefSyncedPointsValueKey = 'synced_points_value';
  static const String prefSyncedPointsMinOrderAmountKey =
      'synced_points_min_order_amount';
  static const String prefSyncedPointsRedeemAmountKey =
      'synced_points_redeem_amount';

  static const int defaultPointsValue = 100;
  static const double defaultPointsMinOrderAmount = 10.0;
  static const double defaultPointsRedeemAmount = 1.0;
  static const int pointsConversionBase = 100;

  // ── Customer Feature Toggle Keys (Credits & Points visibility) ───
  static const String prefCustomerCreditsEnabledKey =
      'configured_customer_credits_enabled';
  static const String prefSyncedCustomerCreditsEnabledKey =
      'synced_customer_credits_enabled';
  static const String prefCustomerPointsEnabledKey =
      'configured_customer_points_enabled';
  static const String prefSyncedCustomerPointsEnabledKey =
      'synced_customer_points_enabled';
  static const String prefSalesCommissionEnabledKey =
      'configured_sales_commission_enabled';
  static const String prefSyncedSalesCommissionEnabledKey =
      'synced_sales_commission_enabled';
  static const String prefKdsSyncWindowMinutesKey =
      'configured_kds_sync_window_minutes';
  static const String prefSyncedKdsSyncWindowMinutesKey =
      'synced_kds_sync_window_minutes';
  static const String prefDirectCloseTicketKey =
      'configured_direct_close_ticket';
  static const String prefSyncedDirectCloseTicketKey =
      'synced_direct_close_ticket';
  static const String prefPendingEmergencyTrainEnabledKey =
      'configured_pending_emergency_train_enabled';
  static const String prefSyncedPendingEmergencyTrainEnabledKey =
      'synced_pending_emergency_train_enabled';
  static const String prefPendingEmergencyTrainIntervalSecondsKey =
      'configured_pending_emergency_train_interval_seconds';
  static const String prefSyncedPendingEmergencyTrainIntervalSecondsKey =
      'synced_pending_emergency_train_interval_seconds';
  static const int defaultPendingEmergencyTrainIntervalSeconds = 30;
  static const int minPendingEmergencyTrainIntervalSeconds = 15;
  static const int maxPendingEmergencyTrainIntervalSeconds = 3600;
  static const int minCustomPendingEmergencyTrainMinutes = 1;
  static const int maxCustomPendingEmergencyTrainMinutes = 60;
  static const List<int> presetPendingEmergencyTrainIntervalsSeconds = [
    15,
    30,
    60,
  ];
  static const String prefPendingEmergencyTrainSpeedKey =
      'configured_pending_emergency_train_speed';
  static const String prefSyncedPendingEmergencyTrainSpeedKey =
      'synced_pending_emergency_train_speed';
  static const int defaultPendingEmergencyTrainSpeed = 50;
  static const int minPendingEmergencyTrainSpeed = 1;
  static const int maxPendingEmergencyTrainSpeed = 100;
  static const String prefAutoSwitchOnlineEnabledKey =
      'offline_auto_switch_online_enabled';
  static const String prefAutoSwitchOnlineIntervalSecondsKey =
      'offline_auto_switch_online_interval_seconds';
  static const int defaultAutoSwitchOnlineIntervalSeconds = 30;
  static const int minAutoSwitchOnlineIntervalSeconds = 10;
  static const int maxAutoSwitchOnlineIntervalSeconds = 3600;
  static const int minCustomAutoSwitchOnlineMinutes = 1;
  static const int maxCustomAutoSwitchOnlineMinutes = 60;
  static const List<int> presetAutoSwitchOnlineIntervalsSeconds = [
    30,
    60,
    120,
    300,
  ];

  int _cachedPointsValue = defaultPointsValue;
  double _cachedPointsMinOrderAmount = defaultPointsMinOrderAmount;
  double _cachedPointsRedeemAmount = defaultPointsRedeemAmount;
  bool _cachedCustomerCreditsEnabled = true;
  bool _cachedCustomerPointsEnabled = true;
  bool _cachedSalesCommissionEnabled = false;
  int _cachedKdsSyncWindowMinutes = 15;
  bool _cachedDirectCloseTicket = true;
  bool _cachedPendingTrainEnabled = false;
  int _cachedPendingTrainIntervalSeconds =
      defaultPendingEmergencyTrainIntervalSeconds;
  int _cachedPendingTrainSpeed = defaultPendingEmergencyTrainSpeed;
  final ValueNotifier<bool> pendingTrainEnabledNotifier =
      ValueNotifier<bool>(false);
  final ValueNotifier<int> pendingTrainIntervalSecondsNotifier =
      ValueNotifier<int>(defaultPendingEmergencyTrainIntervalSeconds);
  final ValueNotifier<int> pendingTrainSpeedNotifier =
      ValueNotifier<int>(defaultPendingEmergencyTrainSpeed);
  bool _cachedAutoSwitchOnlineEnabled = false;
  int _cachedAutoSwitchOnlineIntervalSeconds =
      defaultAutoSwitchOnlineIntervalSeconds;
  int get cachedPointsValue => _cachedPointsValue;
  double get cachedPointsMinOrderAmount => _cachedPointsMinOrderAmount;
  double get cachedPointsRedeemAmount => _cachedPointsRedeemAmount;
  bool get cachedCustomerCreditsEnabled => _cachedCustomerCreditsEnabled;
  bool get cachedCustomerPointsEnabled => _cachedCustomerPointsEnabled;
  bool get cachedSalesCommissionEnabled => _cachedSalesCommissionEnabled;
  int get cachedKdsSyncWindowMinutes => _cachedKdsSyncWindowMinutes;
  bool get cachedDirectCloseTicket => _cachedDirectCloseTicket;
  bool get cachedPendingTrainEnabled => _cachedPendingTrainEnabled;
  int get cachedPendingTrainIntervalSeconds =>
      _cachedPendingTrainIntervalSeconds;
  int get cachedPendingTrainSpeed => _cachedPendingTrainSpeed;
  bool get cachedAutoSwitchOnlineEnabled => _cachedAutoSwitchOnlineEnabled;
  int get cachedAutoSwitchOnlineIntervalSeconds =>
      _cachedAutoSwitchOnlineIntervalSeconds;

  // ── SQLite DB for local persistent settings ───────────────────────
  static Database? _sqliteDb;
  static bool _sqliteUnavailable = false;

  @visibleForTesting
  static void setMockSqliteDb(Database? db) {
    _sqliteDb = db;
    _sqliteUnavailable = (db == null);
  }

  static Future<Database?> _getSqliteDb() async {
    if (_sqliteDb != null && _sqliteDb!.isOpen) return _sqliteDb;
    if (_sqliteUnavailable) return null;
    if (Platform.environment.containsKey('FLUTTER_TEST')) {
      _sqliteUnavailable = true;
      return null;
    }
    try {
      if (kIsWeb) {
        _sqliteUnavailable = true;
        return null;
      }
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        ffi.sqfliteFfiInit();
        final factory = ffi.databaseFactoryFfi;
        final dir = (await getApplicationSupportDirectory()).path;
        final dbPath = p.join(dir, 'pos_app_settings.db');
        _sqliteDb = await factory.openDatabase(dbPath);
      } else {
        final dir = (await getApplicationSupportDirectory()).path;
        final dbPath = p.join(dir, 'pos_app_settings.db');
        _sqliteDb = await openDatabase(dbPath);
      }
      await _sqliteDb?.execute('''
        CREATE TABLE IF NOT EXISTS app_settings (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        )
      ''');
      await _sqliteDb?.execute('''
        CREATE TABLE IF NOT EXISTS floors (
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          table_count INTEGER DEFAULT 0
        )
      ''');
      await _sqliteDb?.execute('''
        CREATE TABLE IF NOT EXISTS taxes (
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          percentage REAL NOT NULL DEFAULT 0.0,
          status TEXT NOT NULL DEFAULT 'Active'
        )
      ''');
      await _sqliteDb?.execute('''
        CREATE TABLE IF NOT EXISTS tax_groups (
          id INTEGER PRIMARY KEY,
          name TEXT NOT NULL,
          description TEXT,
          status TEXT NOT NULL DEFAULT 'Active',
          total_percentage REAL NOT NULL DEFAULT 0.0,
          taxes_json TEXT NOT NULL DEFAULT '[]'
        )
      ''');
      return _sqliteDb;
    } catch (e) {
      debugPrint('SettingsService SQLite init warning: $e');
      _sqliteUnavailable = true;
      return null;
    }
  }

  Future<String?> _getSqliteValue(String key) async {
    try {
      final db = await _getSqliteDb();
      if (db != null) {
        final rows = await db.query(
          'app_settings',
          columns: ['value'],
          where: 'key = ?',
          whereArgs: [key],
          limit: 1,
        );
        if (rows.isNotEmpty) {
          return rows.first['value'] as String?;
        }
      }
    } catch (e) {
      debugPrint('SettingsService SQLite read warning ($key): $e');
    }
    return null;
  }

  Future<void> _setSqliteValue(String key, String value) async {
    try {
      final db = await _getSqliteDb();
      if (db != null) {
        await db.insert(
          'app_settings',
          {'key': key, 'value': value},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    } catch (e) {
      debugPrint('SettingsService SQLite write warning ($key): $e');
    }
  }

  // ── SQLite Floors helpers ────────────────────────────────────────

  /// Read all floors from SQLite local database (0ms local fetch)
  Future<List<FloorModel>> getFloorsFromSqlite() async {
    try {
      final db = await _getSqliteDb();
      if (db != null) {
        final rows = await db.query('floors', orderBy: 'id ASC');
        if (rows.isNotEmpty) {
          return rows.map((r) => FloorModel.fromJson(r)).toList();
        }
      }
    } catch (e) {
      debugPrint('SettingsService getFloorsFromSqlite warning: $e');
    }
    return [];
  }

  /// Replace all floors in SQLite with the given list
  Future<void> saveFloorsToSqlite(List<FloorModel> floors) async {
    try {
      final db = await _getSqliteDb();
      if (db != null) {
        await db.delete('floors');
        final batch = db.batch();
        for (final f in floors) {
          batch.insert('floors', {
            'id': f.id,
            'name': f.name,
            'table_count': f.tableCount,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
      }
    } catch (e) {
      debugPrint('SettingsService saveFloorsToSqlite warning: $e');
    }
  }

  /// Insert single floor in SQLite
  Future<void> insertFloorInSqlite(FloorModel floor) async {
    try {
      final db = await _getSqliteDb();
      if (db != null) {
        await db.insert('floors', {
          'id': floor.id,
          'name': floor.name,
          'table_count': floor.tableCount,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    } catch (e) {
      debugPrint('SettingsService insertFloorInSqlite warning: $e');
    }
  }

  /// Update floor name in SQLite
  Future<void> updateFloorInSqlite(int id, String name) async {
    try {
      final db = await _getSqliteDb();
      if (db != null) {
        await db.update('floors', {'name': name}, where: 'id = ?', whereArgs: [id]);
      }
    } catch (e) {
      debugPrint('SettingsService updateFloorInSqlite warning: $e');
    }
  }

  /// Delete single floor from SQLite
  Future<void> deleteFloorFromSqlite(int id) async {
    try {
      final db = await _getSqliteDb();
      if (db != null) {
        await db.delete('floors', where: 'id = ?', whereArgs: [id]);
      }
    } catch (e) {
      debugPrint('SettingsService deleteFloorFromSqlite warning: $e');
    }
  }

  // ── Sync Settings keys ───────────────────────────────────────────
  // These are written by [syncSettings] and read across the app via
  // [getLocalTax], [getLocalFloors], [getLocalTables], and
  // [getLocalPaymentMethods] backed by SharedPreferences.
  static const String prefSyncedTaxKey = 'synced_tax_percentage';
  static const String prefSyncedFloorsKey = 'synced_floors_json';
  static const String prefSyncedTablesKey = 'synced_tables_json';
  static const String prefSyncedPaymentMethodsKey = 'synced_payment_methods_json';
  static const String prefSyncedPosPaymentMethodsKey = 'synced_pos_payment_methods_json';
  static const String prefSyncedSettingsJsonKey = 'synced_settings_json';
  static const String prefSyncedShiftIdKey = 'synced_cash_shift_id';
  static const String prefSyncedSettingsAt = 'synced_settings_at';
  static const String prefSyncedLanPrinterCountKey = 'synced_lan_printer_count';
  static const String prefShowPrintQrCartKey = 'show_print_qr_cart';
  static const String prefQrOrderTypeKey = 'configured_qr_order_type';
  static const String prefSyncedQrOrderTypeKey = 'synced_qr_order_type';
  static const int kQrOrderTypeDynamic = 0;
  static const int kQrOrderTypeStatic = 1;

  /// Incremented whenever [syncSettings] updates local synced data.
  final ValueNotifier<int> syncRevision = ValueNotifier<int>(0);

  Future<Map<String, dynamic>>? _syncInFlight;

  /// For unit testing only: resets the in-flight deduplication future.
  void resetSyncInFlight() {
    _syncInFlight = null;
  }

  /// Clears branch-synced settings, floor/tax caches, and operational prefs
  /// when the device switches to another `(business_id, location_id)`.
  Future<void> clearBranchSyncedSettings() async {
    _cachedTaxes = const [];
    _cachedTaxGroups = const [];
    _cachedActiveTaxGroup = null;
    _cachedProductBasedTaxAllowed = false;
    _cachedProductBasedTaxEnabled = false;
    _cachedTaxMode = 'overall_tax_only';
    taxesNotifier.value = const [];
    taxGroupsNotifier.value = const [];
    activeTaxGroupNotifier.value = null;
    productBasedTaxAllowedNotifier.value = false;
    productBasedTaxEnabledNotifier.value = false;
    taxModeNotifier.value = 'overall_tax_only';
    resetSyncInFlight();

    try {
      final prefs = await SharedPreferences.getInstance();
      const branchKeys = [
        prefTaxKey,
        prefTaxesJsonKey,
        prefTaxGroupsJsonKey,
        prefActiveTaxGroupIdKey,
        prefActiveTaxGroupJsonKey,
        prefProductBasedTaxAllowedKey,
        prefSyncedProductBasedTaxAllowedKey,
        prefProductBasedTaxEnabledKey,
        prefSyncedProductBasedTaxEnabledKey,
        prefTaxModeKey,
        prefRoundOffEnabledKey,
        prefRoundOffTypeKey,
        prefRoundOffValueKey,
        prefSyncedRoundOffEnabledKey,
        prefSyncedRoundOffTypeKey,
        prefSyncedRoundOffValueKey,
        prefPointsValueKey,
        prefPointsMinOrderAmountKey,
        prefPointsRedeemAmountKey,
        prefSyncedPointsValueKey,
        prefSyncedPointsMinOrderAmountKey,
        prefSyncedPointsRedeemAmountKey,
        prefCustomerCreditsEnabledKey,
        prefSyncedCustomerCreditsEnabledKey,
        prefCustomerPointsEnabledKey,
        prefSyncedCustomerPointsEnabledKey,
        prefSalesCommissionEnabledKey,
        prefSyncedSalesCommissionEnabledKey,
        prefKdsSyncWindowMinutesKey,
        prefSyncedKdsSyncWindowMinutesKey,
        prefDirectCloseTicketKey,
        prefSyncedDirectCloseTicketKey,
        prefSyncedTaxKey,
        prefSyncedFloorsKey,
        prefSyncedTablesKey,
        prefSyncedPaymentMethodsKey,
        prefSyncedPosPaymentMethodsKey,
        prefSyncedSettingsJsonKey,
        prefSyncedShiftIdKey,
        prefSyncedSettingsAt,
        prefSyncedLanPrinterCountKey,
        prefShowPrintQrCartKey,
        prefQrOrderTypeKey,
        prefSyncedQrOrderTypeKey,
      ];
      for (final key in branchKeys) {
        await prefs.remove(key);
      }
    } catch (_) {}

    try {
      final db = await _getSqliteDb();
      if (db != null) {
        await db.delete('app_settings');
        await db.delete('floors');
        await db.delete('taxes');
        await db.delete('tax_groups');
      }
    } catch (e) {
      debugPrint('SettingsService clearBranchSyncedSettings sqlite warning: $e');
    }

    syncRevision.value++;
  }

  /// Get tax percentage from local cache (default 0.0%) without hitting the network
  Future<double> getTaxPercentage() async {
    // 1. Try SQLite first
    final sqliteVal =
        await _getSqliteValue('tax_percentage') ??
        await _getSqliteValue('synced_tax_percentage');
    if (sqliteVal != null) {
      final tax = double.tryParse(sqliteVal);
      if (tax != null) return tax;
    }

    // 2. Fallback to SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final tax =
          prefs.getDouble(prefTaxKey) ?? prefs.getDouble(prefSyncedTaxKey);
      if (tax != null) return tax;
    } catch (_) {}

    return 0.0;
  }

  /// Save configured tax percentage to SQLite, local cache, and backend MySQL
  Future<Map<String, dynamic>> setTaxPercentage(double taxPct) async {
    // 1. Write to SQLite immediately
    await _setSqliteValue('tax_percentage', taxPct.toString());
    await _setSqliteValue('synced_tax_percentage', taxPct.toString());

    // 2. Write to SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(prefTaxKey, taxPct);
      await prefs.setDouble(prefSyncedTaxKey, taxPct);
    } catch (_) {}

    // 3. Sync with backend API (strictly skip HTTP when Offline Mode is active)
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': true,
        'offline_mode': true,
        'message': 'Saved locally (Offline Mode).',
      };
    }

    try {
      final bId = await _resolveBusinessId();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
      final response = await client
          .post(
            uri,
            headers: await _headers(isJson: true),
            body: jsonEncode({
              if (bId.isNotEmpty) 'business_id': bId,
              'setting_key': 'tax_percentage',
              'setting_value': taxPct.toString(),
            }),
          )
          .timeout(const Duration(seconds: 10));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Alias for setTaxPercentage
  Future<Map<String, dynamic>> saveTaxPercentage(double taxPct) => setTaxPercentage(taxPct);

  // ── Round-Off Configuration ──────────────────────────────────────

  /// Get round-off settings from local cache (SQLite / SharedPreferences)
  Future<({bool enabled, String type, double value})> getRoundOffSettings() async {
    // 1. Try SQLite first
    final sqliteEnabled = await _getSqliteValue('round_off_enabled') ??
        await _getSqliteValue('synced_round_off_enabled');
    final sqliteType = await _getSqliteValue('round_off_type') ??
        await _getSqliteValue('synced_round_off_type');
    final sqliteValue = await _getSqliteValue('round_off_value') ??
        await _getSqliteValue('synced_round_off_value');

    bool? enabled;
    if (sqliteEnabled != null) {
      enabled = sqliteEnabled == 'true' || sqliteEnabled == '1';
    }

    String? type = sqliteType;
    double? val = sqliteValue != null ? double.tryParse(sqliteValue) : null;

    // 2. Try SharedPreferences
    if (enabled == null || type == null || val == null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        enabled ??= prefs.getBool(prefRoundOffEnabledKey) ??
            prefs.getBool(prefSyncedRoundOffEnabledKey);
        type ??= prefs.getString(prefRoundOffTypeKey) ??
            prefs.getString(prefSyncedRoundOffTypeKey);
        val ??= prefs.getDouble(prefRoundOffValueKey) ??
            prefs.getDouble(prefSyncedRoundOffValueKey);
      } catch (_) {}
    }

    return (
      enabled: enabled ?? true,
      type: (type != null && type.isNotEmpty) ? type : kRoundOffTypeUp,
      value: (val != null && val > 0) ? val : 0.05,
    );
  }

  /// Save configured round-off settings to SQLite, local cache, and backend MySQL
  Future<Map<String, dynamic>> setRoundOffSettings({
    required bool enabled,
    required String type,
    required double value,
  }) async {
    final valStr = value.toStringAsFixed(2);
    final enabledStr = enabled ? 'true' : 'false';

    // 1. Write to SQLite
    await _setSqliteValue('round_off_enabled', enabledStr);
    await _setSqliteValue('synced_round_off_enabled', enabledStr);
    await _setSqliteValue('round_off_type', type);
    await _setSqliteValue('synced_round_off_type', type);
    await _setSqliteValue('round_off_value', valStr);
    await _setSqliteValue('synced_round_off_value', valStr);

    // 2. Write to SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefRoundOffEnabledKey, enabled);
      await prefs.setBool(prefSyncedRoundOffEnabledKey, enabled);
      await prefs.setString(prefRoundOffTypeKey, type);
      await prefs.setString(prefSyncedRoundOffTypeKey, type);
      await prefs.setDouble(prefRoundOffValueKey, value);
      await prefs.setDouble(prefSyncedRoundOffValueKey, value);
    } catch (_) {}

    // 3. Sync to backend API (/api/settings)
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': true,
        'offline_mode': true,
        'message': 'Saved locally (Offline Mode).',
      };
    }

    try {
      final bId = await _resolveBusinessId();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
      final response = await client
          .post(
            uri,
            headers: await _headers(isJson: true),
            body: jsonEncode({
              if (bId.isNotEmpty) 'business_id': bId,
              'settings': {
                'round_off_enabled': enabledStr,
                'round_off_type': type,
                'round_off_value': valStr,
              }
            }),
          )
          .timeout(const Duration(seconds: 10));

      final res = ApiErrorHelper.fromHttpResponse(response);
      if (response.statusCode == 200 && res['success'] == true) {
        syncRevision.value++;
        return {'success': true, 'message': res['message'] ?? 'Settings saved'};
      }
      return res;
    } catch (e) {
      debugPrint('SettingsService.setRoundOffSettings backend sync warning: $e');
      syncRevision.value++;
      return ApiErrorHelper.fromException(e);
    }
  }

  // ── Customer Points Configuration & Math Helpers ────────────────

  static double _round2(double v) =>
      double.parse((v + 1e-12).toStringAsFixed(2));

  static double _floor2(double v) =>
      ((v + 1e-9) * 100).floorToDouble() / 100.0;

  static double computePointsValueInCurrency(
    int points, {
    double redeemAmount = defaultPointsRedeemAmount,
  }) {
    if (points <= 0 || redeemAmount <= 0) return 0.0;
    return _round2((points / pointsConversionBase) * redeemAmount);
  }

  static double computeMaxRedeemableCurrency(
    int availablePoints, {
    double redeemAmount = defaultPointsRedeemAmount,
  }) {
    if (availablePoints <= 0 || redeemAmount <= 0) return 0.0;
    return _floor2((availablePoints / pointsConversionBase) * redeemAmount);
  }

  static int computePointsRequiredForCurrency(
    double currencyAmount, {
    double redeemAmount = defaultPointsRedeemAmount,
  }) {
    final amt = _round2(currencyAmount);
    if (amt <= 0 || redeemAmount <= 0) return 0;
    final raw = (amt * pointsConversionBase) / redeemAmount;
    final pts = (raw - 1e-9).ceil();
    return pts < 1 ? 1 : pts;
  }

  static bool isPointsPaymentMethod(String? method) {
    final norm = (method ?? '').trim().toLowerCase();
    return norm == 'points' ||
        norm == 'point' ||
        norm == 'customer points' ||
        norm == 'loyalty points';
  }

  static bool hasPointsPaymentUsed({
    String? paymentMethod,
    List<Map<String, dynamic>>? splitPayments,
  }) {
    if (isPointsPaymentMethod(paymentMethod)) return true;
    if (splitPayments == null || splitPayments.isEmpty) return false;
    for (final line in splitPayments) {
      final m = (line['payment_method'] ??
              line['paymentMethod'] ??
              line['method'] ??
              '')
          .toString();
      if (!isPointsPaymentMethod(m)) continue;
      final amt = double.tryParse('${line['amount'] ?? 0}') ?? 0.0;
      final pts = int.tryParse('${line['points_used'] ?? line['points'] ?? 0}') ?? 0;
      if (amt > 0 || pts > 0) return true;
    }
    return false;
  }

  static int calculateEarnedPoints({
    required String orderStatus,
    required int? customerId,
    required double qualifyingAmount,
    required String? paymentMethod,
    List<Map<String, dynamic>>? splitPayments,
    int pointsValue = defaultPointsValue,
    double minOrderAmount = defaultPointsMinOrderAmount,
  }) {
    if (orderStatus.trim() != 'Completed') return 0;
    if (customerId == null || customerId <= 0) return 0;
    if (pointsValue <= 0) return 0;
    if (hasPointsPaymentUsed(
      paymentMethod: paymentMethod,
      splitPayments: splitPayments,
    )) {
      return 0;
    }
    if (_round2(qualifyingAmount) < _round2(minOrderAmount)) return 0;
    return pointsValue;
  }

  /// Retrieves Customer Points settings from local SQLite / SharedPreferences cache.
  /// Never calls backend Settings API during cart/payment interactions.
  Future<({int pointsValue, double minOrderAmount, double redeemAmount})>
      getPointsSettings() async {
    final sqlitePts = await _getSqliteValue('points_value') ??
        await _getSqliteValue('synced_points_value');
    final sqliteMin = await _getSqliteValue('points_min_order_amount') ??
        await _getSqliteValue('synced_points_min_order_amount');
    final sqliteRedeem = await _getSqliteValue('points_redeem_amount') ??
        await _getSqliteValue('synced_points_redeem_amount');

    int? ptsVal = sqlitePts != null ? int.tryParse(sqlitePts.trim()) : null;
    double? minAmt =
        sqliteMin != null ? double.tryParse(sqliteMin.trim()) : null;
    double? redeemAmt =
        sqliteRedeem != null ? double.tryParse(sqliteRedeem.trim()) : null;

    if (ptsVal == null || minAmt == null || redeemAmt == null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        ptsVal ??= prefs.getInt(prefPointsValueKey) ??
            prefs.getInt(prefSyncedPointsValueKey);
        minAmt ??= prefs.getDouble(prefPointsMinOrderAmountKey) ??
            prefs.getDouble(prefSyncedPointsMinOrderAmountKey);
        redeemAmt ??= prefs.getDouble(prefPointsRedeemAmountKey) ??
            prefs.getDouble(prefSyncedPointsRedeemAmountKey);
      } catch (_) {}
    }

    final resolvedPts =
        (ptsVal != null && ptsVal >= 0) ? ptsVal : defaultPointsValue;
    final resolvedMin = (minAmt != null && minAmt >= 0)
        ? _round2(minAmt)
        : defaultPointsMinOrderAmount;
    final resolvedRedeem = (redeemAmt != null && redeemAmt > 0)
        ? _round2(redeemAmt)
        : defaultPointsRedeemAmount;

    _cachedPointsValue = resolvedPts;
    _cachedPointsMinOrderAmount = resolvedMin;
    _cachedPointsRedeemAmount = resolvedRedeem;

    return (
      pointsValue: resolvedPts,
      minOrderAmount: resolvedMin,
      redeemAmount: resolvedRedeem,
    );
  }

  Future<void> _persistPointsLocal({
    required int pointsValue,
    required double minOrderAmount,
    required double redeemAmount,
    SharedPreferences? prefsOverride,
  }) async {
    final ptsStr = pointsValue.toString();
    final minStr = minOrderAmount.toStringAsFixed(2);
    final redeemStr = redeemAmount.toStringAsFixed(2);

    _cachedPointsValue = pointsValue;
    _cachedPointsMinOrderAmount = minOrderAmount;
    _cachedPointsRedeemAmount = redeemAmount;

    await _setSqliteValue('points_value', ptsStr);
    await _setSqliteValue('synced_points_value', ptsStr);
    await _setSqliteValue('points_min_order_amount', minStr);
    await _setSqliteValue('synced_points_min_order_amount', minStr);
    await _setSqliteValue('points_redeem_amount', redeemStr);
    await _setSqliteValue('synced_points_redeem_amount', redeemStr);

    try {
      final prefs = prefsOverride ?? await SharedPreferences.getInstance();
      await prefs.setInt(prefPointsValueKey, pointsValue);
      await prefs.setInt(prefSyncedPointsValueKey, pointsValue);
      await prefs.setDouble(prefPointsMinOrderAmountKey, minOrderAmount);
      await prefs.setDouble(prefSyncedPointsMinOrderAmountKey, minOrderAmount);
      await prefs.setDouble(prefPointsRedeemAmountKey, redeemAmount);
      await prefs.setDouble(prefSyncedPointsRedeemAmountKey, redeemAmount);
    } catch (_) {}
  }

  /// Validates and saves Customer Points configuration locally + backend `/api/settings`.
  Future<Map<String, dynamic>> setPointsSettings({
    required int pointsValue,
    required double minOrderAmount,
    required double redeemAmount,
  }) async {
    if (pointsValue < 0) {
      return {
        'success': false,
        'message': 'Points Value must be 0 or greater.',
      };
    }
    if (!minOrderAmount.isFinite || minOrderAmount < 0) {
      return {
        'success': false,
        'message': 'Minimum Order Amount must be 0 or greater.',
      };
    }
    if (!redeemAmount.isFinite || redeemAmount <= 0) {
      return {
        'success': false,
        'message': 'Points Redemption Amount must be greater than 0.',
      };
    }

    final normMin = _round2(minOrderAmount);
    final normRedeem = _round2(redeemAmount);

    try {
      final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
      final bId = await _resolveBusinessId();
      final response = await client
          .post(
            uri,
            headers: await _headers(isJson: true),
            body: jsonEncode({
              if (bId.isNotEmpty) 'business_id': bId,
              'settings': {
                'points_value': pointsValue.toString(),
                'points_min_order_amount': normMin.toStringAsFixed(2),
                'points_redeem_amount': normRedeem.toStringAsFixed(2),
              }
            }),
          )
          .timeout(const Duration(seconds: 10));

      final parsed = ApiErrorHelper.fromHttpResponse(response);
      if (response.statusCode == 200 && parsed['success'] == true) {
        await _persistPointsLocal(
          pointsValue: pointsValue,
          minOrderAmount: normMin,
          redeemAmount: normRedeem,
        );
        syncRevision.value++;
        return {
          'success': true,
          'message':
              parsed['message'] ?? 'Customer Points configuration saved.',
          'points_value': pointsValue,
          'points_min_order_amount': normMin,
          'points_redeem_amount': normRedeem,
        };
      }
      return parsed;
    } catch (e) {
      debugPrint('SettingsService.setPointsSettings backend warning: $e');
      await _persistPointsLocal(
        pointsValue: pointsValue,
        minOrderAmount: normMin,
        redeemAmount: normRedeem,
      );
      syncRevision.value++;
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Get product grid column count (3, 4, 5, 6, 7; default 4)
  Future<int> getProductGridColumns() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cols = prefs.getInt(prefGridColumnsKey);
      if (cols != null && cols >= 3 && cols <= 7) {
        return cols;
      }
    } catch (_) {}
    return 4; // Default 4 products per row
  }

  /// Save product grid column count (3, 4, 5, 6, 7)
  Future<bool> setProductGridColumns(int columns) async {
    if (columns < 3 || columns > 7) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(prefGridColumnsKey, columns);

      // Optionally sync to backend setting key
      if (AppModeController.instance.isOfflineMode) return true;
      final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
      await client.post(
        uri,
        headers: await _headers(isJson: true),
        body: jsonEncode({
          if ((await _resolveBusinessId()).isNotEmpty) 'business_id': await _resolveBusinessId(),
          'setting_key': 'product_grid_columns',
          'setting_value': columns.toString(),
        }),
      ).timeout(const Duration(seconds: 5));
      return true;
    } catch (_) {
      return true; // Still saved locally
    }
  }

  /// Get ODS card grid column count (4, 5, or 6; default 4) from SQLite/cache
  Future<int> getOdsCardGridColumns() async {
    // 1. Try SQLite first
    final sqliteVal = await _getSqliteValue('ods_card_grid_columns');
    if (sqliteVal != null) {
      final cols = int.tryParse(sqliteVal);
      if (cols != null && (cols == 4 || cols == 5 || cols == 6)) {
        return cols;
      }
    }

    // 2. Fallback to SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final cols = prefs.getInt(prefOdsGridColumnsKey);
      if (cols != null && (cols == 4 || cols == 5 || cols == 6)) {
        return cols;
      }
    } catch (_) {}

    return 4; // Default 4 cards per row
  }

  /// Save ODS card grid column count (4, 5, or 6) to SQLite and local cache
  Future<bool> setOdsCardGridColumns(int columns) async {
    if (columns != 4 && columns != 5 && columns != 6) return false;

    // 1. Save to SQLite
    await _setSqliteValue('ods_card_grid_columns', columns.toString());

    // 2. Save to SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(prefOdsGridColumnsKey, columns);
    } catch (_) {}

    // 3. Sync to backend setting key if available
    if (!AppModeController.instance.isOfflineMode) {
      try {
        final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
        await client.post(
          uri,
          headers: await _headers(isJson: true),
          body: jsonEncode({
            if ((await _resolveBusinessId()).isNotEmpty) 'business_id': await _resolveBusinessId(),
            'setting_key': 'ods_card_grid_columns',
            'setting_value': columns.toString(),
          }),
        ).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }

    return true;
  }

  /// Get KDS card grid column count (1, 2, or 3; default 1) from SQLite/cache
  Future<int> getKdsCardGridColumns() async {
    // 1. Try SQLite first
    final sqliteVal = await _getSqliteValue('kds_card_grid_columns');
    if (sqliteVal != null) {
      final cols = int.tryParse(sqliteVal);
      if (cols != null && (cols == 1 || cols == 2 || cols == 3)) {
        return cols;
      }
    }

    // 2. Fallback to SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final cols = prefs.getInt(prefKdsGridColumnsKey);
      if (cols != null && (cols == 1 || cols == 2 || cols == 3)) {
        return cols;
      }
    } catch (_) {}

    return 1; // Default 1 card per row
  }

  /// Save KDS card grid column count (1, 2, or 3) to SQLite and local cache
  Future<bool> setKdsCardGridColumns(int columns) async {
    if (columns != 1 && columns != 2 && columns != 3) return false;

    // 1. Save to SQLite
    await _setSqliteValue('kds_card_grid_columns', columns.toString());

    // 2. Save to SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(prefKdsGridColumnsKey, columns);
    } catch (_) {}

    // 3. Sync to backend setting key if available
    if (!AppModeController.instance.isOfflineMode) {
      try {
        final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
        await client.post(
          uri,
          headers: await _headers(isJson: true),
          body: jsonEncode({
            if ((await _resolveBusinessId()).isNotEmpty) 'business_id': await _resolveBusinessId(),
            'setting_key': 'kds_card_grid_columns',
            'setting_value': columns.toString(),
          }),
        ).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }

    return true;
  }

  /// Get KDS layout orientation ('Vertical' or 'Horizontal'; default 'Vertical')
  Future<String> getKdsOrientation() async {
    // 1. Try SQLite first
    final sqliteVal = await _getSqliteValue('kds_orientation');
    if (sqliteVal != null && (sqliteVal == 'Vertical' || sqliteVal == 'Horizontal')) {
      return sqliteVal;
    }

    // 2. Fallback to SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final ori = prefs.getString(prefKdsOrientationKey);
      if (ori != null && (ori == 'Vertical' || ori == 'Horizontal')) {
        return ori;
      }
    } catch (_) {}

    return 'Vertical'; // Default Vertical
  }

  /// Save KDS layout orientation ('Vertical' or 'Horizontal') to SQLite and local cache
  Future<bool> setKdsOrientation(String orientation) async {
    if (orientation != 'Vertical' && orientation != 'Horizontal') return false;

    // 1. Save to SQLite
    await _setSqliteValue('kds_orientation', orientation);

    // 2. Save to SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKdsOrientationKey, orientation);
    } catch (_) {}

    // 3. Sync to backend setting key if available (skip HTTP when offline mode)
    if (!AppModeController.instance.isOfflineMode) {
      try {
        final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
        await client.post(
          uri,
          headers: await _headers(isJson: true),
          body: jsonEncode({
            if ((await _resolveBusinessId()).isNotEmpty) 'business_id': await _resolveBusinessId(),
            'setting_key': 'kds_orientation',
            'setting_value': orientation,
          }),
        ).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }

    return true;
  }

  /// Gets KDS ticket passing window in minutes for offline recovery
  /// (`15`, `30`, `60`, or `0` = All Orders; default `15`).
  Future<int> getKdsSyncWindowMinutes() async {
    final sqliteVal = await _getSqliteValue('kds_sync_window_minutes') ??
        await _getSqliteValue('synced_kds_sync_window_minutes');
    if (sqliteVal != null) {
      final parsed = int.tryParse(sqliteVal.trim());
      if (parsed != null && parsed >= 0) {
        _cachedKdsSyncWindowMinutes = parsed;
        return parsed;
      }
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getInt(prefKdsSyncWindowMinutesKey) ??
          prefs.getInt(prefSyncedKdsSyncWindowMinutesKey);
      if (v != null && v >= 0) {
        _cachedKdsSyncWindowMinutes = v;
        return v;
      }
    } catch (_) {}
    _cachedKdsSyncWindowMinutes = 15;
    return 15;
  }

  Future<void> _persistKdsSyncWindowMinutesLocal(
    int minutes, {
    SharedPreferences? prefsOverride,
  }) async {
    final safeMin = minutes < 0 ? 15 : minutes;
    _cachedKdsSyncWindowMinutes = safeMin;
    await _setSqliteValue('kds_sync_window_minutes', safeMin.toString());
    await _setSqliteValue('synced_kds_sync_window_minutes', safeMin.toString());
    SharedPreferences? prefs = prefsOverride;
    if (prefs == null) {
      try {
        prefs = await SharedPreferences.getInstance();
      } catch (_) {}
    }
    try {
      await prefs?.setInt(prefKdsSyncWindowMinutesKey, safeMin);
      await prefs?.setInt(prefSyncedKdsSyncWindowMinutesKey, safeMin);
    } catch (_) {}
  }

  Future<bool> setKdsSyncWindowMinutes(int minutes) async {
    final safeMin = minutes < 0 ? 15 : minutes;
    await _persistKdsSyncWindowMinutesLocal(safeMin);
    if (!AppModeController.instance.isOfflineMode) {
      try {
        final bId = await _resolveBusinessId();
        final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
        await client.post(
          uri,
          headers: await _headers(isJson: true),
          body: jsonEncode({
            if (bId.isNotEmpty) 'business_id': bId,
            'setting_key': 'kds_sync_window_minutes',
            'setting_value': safeMin.toString(),
          }),
        ).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    return true;
  }

  /// Gets whether automatic Offline -> Online mode switching is enabled (default false).
  Future<bool> getAutoSwitchOnlineEnabled() async {
    final sqliteVal = await _getSqliteValue(prefAutoSwitchOnlineEnabledKey);
    if (sqliteVal != null) {
      final parsed = sqliteVal.trim().toLowerCase() == 'true' ||
          sqliteVal.trim() == '1';
      _cachedAutoSwitchOnlineEnabled = parsed;
      return parsed;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final val = prefs.getBool(prefAutoSwitchOnlineEnabledKey);
      if (val != null) {
        _cachedAutoSwitchOnlineEnabled = val;
        return val;
      }
    } catch (_) {}
    _cachedAutoSwitchOnlineEnabled = false;
    return false;
  }

  /// Persists whether automatic Offline -> Online mode switching is enabled locally.
  Future<bool> setAutoSwitchOnlineEnabled(bool enabled) async {
    _cachedAutoSwitchOnlineEnabled = enabled;
    await _setSqliteValue(
      prefAutoSwitchOnlineEnabledKey,
      enabled ? 'true' : 'false',
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefAutoSwitchOnlineEnabledKey, enabled);
    } catch (_) {}
    return true;
  }

  /// Gets the automatic Offline -> Online health-check interval in seconds
  /// (clamped to `10..300`, default `30`).
  Future<int> getAutoSwitchOnlineIntervalSeconds() async {
    final sqliteVal =
        await _getSqliteValue(prefAutoSwitchOnlineIntervalSecondsKey);
    if (sqliteVal != null) {
      final parsed = int.tryParse(sqliteVal.trim());
      if (parsed != null) {
        final safe = parsed.clamp(
          minAutoSwitchOnlineIntervalSeconds,
          maxAutoSwitchOnlineIntervalSeconds,
        );
        _cachedAutoSwitchOnlineIntervalSeconds = safe;
        return safe;
      }
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final val = prefs.getInt(prefAutoSwitchOnlineIntervalSecondsKey);
      if (val != null) {
        final safe = val.clamp(
          minAutoSwitchOnlineIntervalSeconds,
          maxAutoSwitchOnlineIntervalSeconds,
        );
        _cachedAutoSwitchOnlineIntervalSeconds = safe;
        return safe;
      }
    } catch (_) {}
    _cachedAutoSwitchOnlineIntervalSeconds =
        defaultAutoSwitchOnlineIntervalSeconds;
    return defaultAutoSwitchOnlineIntervalSeconds;
  }

  /// Persists the automatic Offline -> Online check interval in seconds locally.
  Future<bool> setAutoSwitchOnlineIntervalSeconds(int seconds) async {
    final safe = seconds.clamp(
      minAutoSwitchOnlineIntervalSeconds,
      maxAutoSwitchOnlineIntervalSeconds,
    );
    _cachedAutoSwitchOnlineIntervalSeconds = safe;
    await _setSqliteValue(
      prefAutoSwitchOnlineIntervalSecondsKey,
      safe.toString(),
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(prefAutoSwitchOnlineIntervalSecondsKey, safe);
    } catch (_) {}
    return true;
  }

  /// Gets whether completing a Dine-In order automatically closes its kitchen ticket (default true).
  Future<bool> getDirectCloseTicket() async {
    final val = await _getSyncedBoolFeature(
      sqliteKey: 'direct_close_ticket',
      syncedSqliteKey: 'synced_direct_close_ticket',
      prefKey: prefDirectCloseTicketKey,
      syncedPrefKey: prefSyncedDirectCloseTicketKey,
      settingsMapKey: 'direct_close_ticket',
      fallback: true,
    );
    _cachedDirectCloseTicket = val;
    return val;
  }

  Future<void> _persistDirectCloseTicketLocal(
    bool enabled, {
    SharedPreferences? prefsOverride,
  }) async {
    _cachedDirectCloseTicket = enabled;
    final strVal = enabled ? 'true' : 'false';
    await _setSqliteValue('direct_close_ticket', strVal);
    await _setSqliteValue('synced_direct_close_ticket', strVal);
    SharedPreferences? prefs = prefsOverride;
    if (prefs == null) {
      try {
        prefs = await SharedPreferences.getInstance();
      } catch (_) {}
    }
    try {
      await prefs?.setBool(prefDirectCloseTicketKey, enabled);
      await prefs?.setBool(prefSyncedDirectCloseTicketKey, enabled);
    } catch (_) {}
  }

  Future<bool> setDirectCloseTicket(bool enabled) async {
    await _persistDirectCloseTicketLocal(enabled);
    if (!AppModeController.instance.isOfflineMode) {
      try {
        final bId = await _resolveBusinessId();
        final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
        await client.post(
          uri,
          headers: await _headers(isJson: true),
          body: jsonEncode({
            if (bId.isNotEmpty) 'business_id': bId,
            'setting_key': 'direct_close_ticket',
            'setting_value': enabled ? 'true' : 'false',
          }),
        ).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    return true;
  }

  /// Gets whether the global Pending Emergency Train overlay bar is enabled (default false).
  Future<bool> getPendingEmergencyTrainEnabled() async {
    final val = await _getSyncedBoolFeature(
      sqliteKey: 'pending_emergency_train_enabled',
      syncedSqliteKey: 'synced_pending_emergency_train_enabled',
      prefKey: prefPendingEmergencyTrainEnabledKey,
      syncedPrefKey: prefSyncedPendingEmergencyTrainEnabledKey,
      settingsMapKey: 'pending_emergency_train_enabled',
      fallback: false,
    );
    _cachedPendingTrainEnabled = val;
    if (pendingTrainEnabledNotifier.value != val) {
      pendingTrainEnabledNotifier.value = val;
    }
    return val;
  }

  Future<void> _persistPendingEmergencyTrainEnabledLocal(
    bool enabled, {
    SharedPreferences? prefsOverride,
  }) async {
    _cachedPendingTrainEnabled = enabled;
    final strVal = enabled ? 'true' : 'false';
    await _setSqliteValue('pending_emergency_train_enabled', strVal);
    await _setSqliteValue('synced_pending_emergency_train_enabled', strVal);
    SharedPreferences? prefs = prefsOverride;
    if (prefs == null) {
      try {
        prefs = await SharedPreferences.getInstance();
      } catch (_) {}
    }
    try {
      await prefs?.setBool(prefPendingEmergencyTrainEnabledKey, enabled);
      await prefs?.setBool(prefSyncedPendingEmergencyTrainEnabledKey, enabled);
    } catch (_) {}
    if (pendingTrainEnabledNotifier.value != enabled) {
      pendingTrainEnabledNotifier.value = enabled;
    }
  }

  Future<bool> setPendingEmergencyTrainEnabled(bool enabled) async {
    await _persistPendingEmergencyTrainEnabledLocal(enabled);
    if (!AppModeController.instance.isOfflineMode) {
      try {
        final bId = await _resolveBusinessId();
        final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
        await client.post(
          uri,
          headers: await _headers(isJson: true),
          body: jsonEncode({
            if (bId.isNotEmpty) 'business_id': bId,
            'setting_key': 'pending_emergency_train_enabled',
            'setting_value': enabled ? 'true' : 'false',
          }),
        ).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    return true;
  }

  /// Gets the Pending Emergency Train display cycle interval in seconds (15..3600, default 30).
  Future<int> getPendingEmergencyTrainIntervalSeconds() async {
    int? parsed;
    final sqliteVal = await _getSqliteValue('pending_emergency_train_interval_seconds') ??
        await _getSqliteValue('synced_pending_emergency_train_interval_seconds');
    if (sqliteVal != null) {
      parsed = int.tryParse(sqliteVal.trim());
    }
    if (parsed == null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        parsed = prefs.getInt(prefPendingEmergencyTrainIntervalSecondsKey) ??
            prefs.getInt(prefSyncedPendingEmergencyTrainIntervalSecondsKey);
      } catch (_) {}
    }
    final safe = (parsed != null && parsed >= minPendingEmergencyTrainIntervalSeconds)
        ? parsed.clamp(
            minPendingEmergencyTrainIntervalSeconds,
            maxPendingEmergencyTrainIntervalSeconds,
          )
        : defaultPendingEmergencyTrainIntervalSeconds;
    _cachedPendingTrainIntervalSeconds = safe;
    if (pendingTrainIntervalSecondsNotifier.value != safe) {
      pendingTrainIntervalSecondsNotifier.value = safe;
    }
    return safe;
  }

  Future<void> _persistPendingEmergencyTrainIntervalLocal(
    int seconds, {
    SharedPreferences? prefsOverride,
  }) async {
    final safe = seconds.clamp(
      minPendingEmergencyTrainIntervalSeconds,
      maxPendingEmergencyTrainIntervalSeconds,
    );
    _cachedPendingTrainIntervalSeconds = safe;
    await _setSqliteValue(
      'pending_emergency_train_interval_seconds',
      safe.toString(),
    );
    await _setSqliteValue(
      'synced_pending_emergency_train_interval_seconds',
      safe.toString(),
    );
    SharedPreferences? prefs = prefsOverride;
    if (prefs == null) {
      try {
        prefs = await SharedPreferences.getInstance();
      } catch (_) {}
    }
    try {
      await prefs?.setInt(prefPendingEmergencyTrainIntervalSecondsKey, safe);
      await prefs?.setInt(
        prefSyncedPendingEmergencyTrainIntervalSecondsKey,
        safe,
      );
    } catch (_) {}
    if (pendingTrainIntervalSecondsNotifier.value != safe) {
      pendingTrainIntervalSecondsNotifier.value = safe;
    }
  }

  Future<bool> setPendingEmergencyTrainIntervalSeconds(int seconds) async {
    final safe = seconds.clamp(
      minPendingEmergencyTrainIntervalSeconds,
      maxPendingEmergencyTrainIntervalSeconds,
    );
    await _persistPendingEmergencyTrainIntervalLocal(safe);
    if (!AppModeController.instance.isOfflineMode) {
      try {
        final bId = await _resolveBusinessId();
        final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
        await client.post(
          uri,
          headers: await _headers(isJson: true),
          body: jsonEncode({
            if (bId.isNotEmpty) 'business_id': bId,
            'setting_key': 'pending_emergency_train_interval_seconds',
            'setting_value': safe.toString(),
          }),
        ).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    return true;
  }

  /// Gets the Pending Emergency Train scroll speed (1..100, default 50).
  Future<int> getPendingEmergencyTrainSpeed() async {
    int? parsed;
    final sqliteVal = await _getSqliteValue('pending_emergency_train_speed') ??
        await _getSqliteValue('synced_pending_emergency_train_speed');
    if (sqliteVal != null) {
      parsed = int.tryParse(sqliteVal.trim());
    }
    if (parsed == null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        parsed = prefs.getInt(prefPendingEmergencyTrainSpeedKey) ??
            prefs.getInt(prefSyncedPendingEmergencyTrainSpeedKey);
      } catch (_) {}
    }
    final safe = parsed != null
        ? parsed.clamp(
            minPendingEmergencyTrainSpeed,
            maxPendingEmergencyTrainSpeed,
          )
        : defaultPendingEmergencyTrainSpeed;
    _cachedPendingTrainSpeed = safe;
    if (pendingTrainSpeedNotifier.value != safe) {
      pendingTrainSpeedNotifier.value = safe;
    }
    return safe;
  }

  Future<void> _persistPendingEmergencyTrainSpeedLocal(
    int speed, {
    SharedPreferences? prefsOverride,
  }) async {
    final safe = speed.clamp(
      minPendingEmergencyTrainSpeed,
      maxPendingEmergencyTrainSpeed,
    );
    _cachedPendingTrainSpeed = safe;
    await _setSqliteValue('pending_emergency_train_speed', safe.toString());
    await _setSqliteValue(
      'synced_pending_emergency_train_speed',
      safe.toString(),
    );
    SharedPreferences? prefs = prefsOverride;
    if (prefs == null) {
      try {
        prefs = await SharedPreferences.getInstance();
      } catch (_) {}
    }
    try {
      await prefs?.setInt(prefPendingEmergencyTrainSpeedKey, safe);
      await prefs?.setInt(prefSyncedPendingEmergencyTrainSpeedKey, safe);
    } catch (_) {}
    if (pendingTrainSpeedNotifier.value != safe) {
      pendingTrainSpeedNotifier.value = safe;
    }
  }

  Future<bool> setPendingEmergencyTrainSpeed(int speed) async {
    final safe = speed.clamp(
      minPendingEmergencyTrainSpeed,
      maxPendingEmergencyTrainSpeed,
    );
    await _persistPendingEmergencyTrainSpeedLocal(safe);
    if (!AppModeController.instance.isOfflineMode) {
      try {
        final bId = await _resolveBusinessId();
        final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
        await client.post(
          uri,
          headers: await _headers(isJson: true),
          body: jsonEncode({
            if (bId.isNotEmpty) 'business_id': bId,
            'setting_key': 'pending_emergency_train_speed',
            'setting_value': safe.toString(),
          }),
        ).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    return true;
  }

  // ── Floor Plan Display Mode ──────────────────────────────────────
  /// Get floor plan display mode (always returns 'fixed')
  Future<String> getFloorPlanMode() async {
    return kFloorPlanModeFixed;
  }

  /// Save floor plan display mode (always 'fixed')
  Future<bool> setFloorPlanMode(String mode) async {
    await _setSqliteValue('floor_plan_mode', kFloorPlanModeFixed);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefFloorPlanModeKey, kFloorPlanModeFixed);
    } catch (_) {}

    return true;
  }

  // ── Dine-In Table View Preference (Grid vs Floor Plan) ───────────
  /// Get Dine-In table view preference ('grid' or 'floor_plan'; default 'grid')
  Future<String> getDineInTableView() async {
    // 1. Try SQLite first
    final sqliteVal = await _getSqliteValue('dine_in_table_view');
    if (sqliteVal != null && (sqliteVal == kDineInViewGrid || sqliteVal == kDineInViewFloorPlan)) {
      return sqliteVal;
    }

    // 2. Fallback to SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final view = prefs.getString(prefDineInTableViewKey);
      if (view != null && (view == kDineInViewGrid || view == kDineInViewFloorPlan)) {
        return view;
      }
    } catch (_) {}

    return kDineInViewGrid; // Default Table Grid
  }

  /// Save Dine-In table view preference ('grid' or 'floor_plan') to SQLite and SharedPreferences
  Future<bool> setDineInTableView(String view) async {
    if (view != kDineInViewGrid && view != kDineInViewFloorPlan) return false;

    // 1. Save to SQLite
    await _setSqliteValue('dine_in_table_view', view);

    // 2. Save to SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefDineInTableViewKey, view);
    } catch (_) {}

    return true;
  }

  /// Get whether product images should be displayed in the product grid (default true)
  Future<bool> getShowProductImages() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final show = prefs.getBool(prefShowProductImagesKey);
      if (show != null) {
        return show;
      }
    } catch (_) {}
    return true; // Default ON (Show product images)
  }

  /// Save product images visibility setting (true = Show Images, false = Hide Images)
  Future<bool> setShowProductImages(bool show) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefShowProductImagesKey, show);
      if (AppModeController.instance.isOfflineMode) return true;

      final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
      await client.post(
        uri,
        headers: await _headers(isJson: true),
        body: jsonEncode({
          if ((await _resolveBusinessId()).isNotEmpty) 'business_id': await _resolveBusinessId(),
          'setting_key': 'show_product_images',
          'setting_value': show.toString(),
        }),
      ).timeout(const Duration(seconds: 5));
      return true;
    } catch (_) {
      return true; // Still saved locally
    }
  }

  /// Get View Orders navigation mode ('individual' or 'common', default 'individual')
  Future<String> getViewOrdersMode() async {
    // 1. Try SQLite first
    final sqliteVal = await _getSqliteValue('view_orders_mode');
    if (sqliteVal != null &&
        (sqliteVal == kViewOrdersModeIndividual || sqliteVal == kViewOrdersModeCommon)) {
      _cachedViewOrdersMode = sqliteVal;
      return sqliteVal;
    }

    // 2. Try SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final mode = prefs.getString(prefViewOrdersModeKey);
      if (mode != null &&
          (mode == kViewOrdersModeIndividual || mode == kViewOrdersModeCommon)) {
        _cachedViewOrdersMode = mode;
        return mode;
      }
    } catch (_) {}

    _cachedViewOrdersMode = kViewOrdersModeIndividual;
    return kViewOrdersModeIndividual; // Default
  }

  /// Save View Orders navigation mode ('individual' or 'common')
  Future<bool> setViewOrdersMode(String mode) async {
    if (mode != kViewOrdersModeIndividual && mode != kViewOrdersModeCommon) return false;
    _cachedViewOrdersMode = mode;

    // 1. Save to SQLite
    await _setSqliteValue('view_orders_mode', mode);

    // 2. Save to SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefViewOrdersModeKey, mode);
    } catch (_) {}

    // 3. Post to backend if online
    if (!AppModeController.instance.isOfflineMode) {
      try {
        final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
        await client.post(
          uri,
          headers: await _headers(isJson: true),
          body: jsonEncode({
            if ((await _resolveBusinessId()).isNotEmpty) 'business_id': await _resolveBusinessId(),
            'setting_key': 'view_orders_mode',
            'setting_value': mode,
          }),
        ).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }

    syncRevision.value++;
    return true;
  }

  /// Get register with password setting (default false) from local data (SQLite/SharedPreferences)
  Future<bool> getRegisterWithPassword() async {
    // 1. Try SQLite first
    final sqliteVal = await _getSqliteValue('register_with_password');
    if (sqliteVal != null) {
      return sqliteVal == 'true' || sqliteVal == '1';
    }

    // 2. Try SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey('register_with_password')) {
        return prefs.getBool('register_with_password') ?? false;
      }
    } catch (_) {}

    return false;
  }

  Future<Map<String, dynamic>> _postSettingKeyWithStatus(
    String settingKey,
    String settingValue,
  ) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': true,
        'offline_mode': true,
        'message': 'Saved locally (Offline Mode).',
      };
    }
    try {
      final bId = await _resolveBusinessId();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
      final response = await client
          .post(
            uri,
            headers: await _headers(isJson: true),
            body: jsonEncode({
              if (bId.isNotEmpty) 'business_id': bId,
              'setting_key': settingKey,
              'setting_value': settingValue,
            }),
          )
          .timeout(const Duration(seconds: 10));
      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Save register with password setting
  Future<bool> setRegisterWithPassword(bool enabled) async {
    final valStr = enabled ? 'true' : 'false';
    await _setSqliteValue('register_with_password', valStr);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('register_with_password', enabled);
    } catch (_) {}

    final res = await _postSettingKeyWithStatus('register_with_password', valStr);
    return res['success'] == true;
  }

  static const Set<String> _legacySmartOrderingHosts = {
    'iq-smart-order.vercel.app',
    'iq-smart-ordering.vercel.app',
    'admin.iqpos.in',
    'localhost',
    '127.0.0.1',
    '192.168.1.6',
  };

  /// Normalizes a Smart Ordering web base URL so empty, loopback, old Admin Panel,
  /// or legacy `iq-smart-ordering.vercel.app` values resolve to [AppConstants.dynamicQrBaseUrl].
  static String normalizeSmartOrderingBaseUrl(String? rawUrl) {
    final trimmed = (rawUrl ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return AppConstants.dynamicQrBaseUrl;
    final uri = Uri.tryParse(trimmed);
    final host = uri?.host.toLowerCase() ?? '';
    if (host.isEmpty || _legacySmartOrderingHosts.contains(host)) {
      return AppConstants.dynamicQrBaseUrl;
    }
    return trimmed;
  }

  /// Get Smart Ordering base web URL from local data (SQLite/SharedPreferences)
  Future<String> getSmartOrderingBaseUrl() async {
    // 1. Try SQLite first
    final sqliteVal = await _getSqliteValue('smart_ordering_base_url');
    if (sqliteVal != null && sqliteVal.isNotEmpty) {
      return normalizeSmartOrderingBaseUrl(sqliteVal);
    }

    // 2. Try SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      final val = prefs.getString('smart_ordering_base_url');
      if (val != null && val.isNotEmpty) {
        return normalizeSmartOrderingBaseUrl(val);
      }
    } catch (_) {}

    return AppConstants.dynamicQrBaseUrl;
  }

  /// Resolves the Smart Ordering base URL used for Dynamic QR printing.
  Future<String> getDynamicQrBaseUrl() async {
    return normalizeSmartOrderingBaseUrl(await getSmartOrderingBaseUrl());
  }

  // ── Combined fetch from local data for Card 4 ───────────────────────────
  /// Fetches register_with_password, smart_ordering_base_url, and show_print_qr_cart directly from local storage.
  Future<({bool registerWithPassword, String smartOrderingUrl, bool showPrintQrInCart})> getSmartOrderingSettings() async {
    final reg = await getRegisterWithPassword();
    final url = await getSmartOrderingBaseUrl();
    final qr = await getShowPrintQrInCart();
    return (
      registerWithPassword: reg,
      smartOrderingUrl: url,
      showPrintQrInCart: qr,
    );
  }

  static bool _parseBoolSetting(dynamic raw, {bool fallback = true}) {
    if (raw == null) return fallback;
    if (raw is bool) return raw;
    if (raw is num) return raw != 0;
    final s = raw.toString().trim().toLowerCase();
    if (s.isEmpty) return fallback;
    if (s == 'true' || s == '1' || s == 'yes' || s == 'on' || s == 'enabled') {
      return true;
    }
    if (s == 'false' || s == '0' || s == 'no' || s == 'off' || s == 'disabled') {
      return false;
    }
    return fallback;
  }

  Future<bool> _getSyncedBoolFeature({
    required String sqliteKey,
    required String syncedSqliteKey,
    required String prefKey,
    required String syncedPrefKey,
    required String settingsMapKey,
    bool fallback = true,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(syncedPrefKey)) {
        return prefs.getBool(syncedPrefKey) ?? fallback;
      }
      if (prefs.containsKey(prefKey)) {
        return prefs.getBool(prefKey) ?? fallback;
      }
    } catch (_) {}

    final sqliteVal = await _getSqliteValue(syncedSqliteKey) ??
        await _getSqliteValue(sqliteKey);
    if (sqliteVal != null && sqliteVal.trim().isNotEmpty) {
      return _parseBoolSetting(sqliteVal, fallback: fallback);
    }

    final settingsMap = await getLocalSettingsMap();
    if (settingsMap.containsKey(settingsMapKey)) {
      return _parseBoolSetting(settingsMap[settingsMapKey], fallback: fallback);
    }

    return fallback;
  }

  Future<void> _persistCustomerFeatureTogglesLocal({
    bool? creditsEnabled,
    bool? pointsEnabled,
    SharedPreferences? prefsOverride,
  }) async {
    SharedPreferences? prefs = prefsOverride;
    if (prefs == null) {
      try {
        prefs = await SharedPreferences.getInstance();
      } catch (_) {}
    }

    if (creditsEnabled != null) {
      _cachedCustomerCreditsEnabled = creditsEnabled;
      final strVal = creditsEnabled ? 'true' : 'false';
      await _setSqliteValue('customer_credits_enabled', strVal);
      await _setSqliteValue('synced_customer_credits_enabled', strVal);
      try {
        await prefs?.setBool(prefCustomerCreditsEnabledKey, creditsEnabled);
        await prefs?.setBool(prefSyncedCustomerCreditsEnabledKey, creditsEnabled);
      } catch (_) {}
    }

    if (pointsEnabled != null) {
      _cachedCustomerPointsEnabled = pointsEnabled;
      final strVal = pointsEnabled ? 'true' : 'false';
      await _setSqliteValue('customer_points_enabled', strVal);
      await _setSqliteValue('synced_customer_points_enabled', strVal);
      try {
        await prefs?.setBool(prefCustomerPointsEnabledKey, pointsEnabled);
        await prefs?.setBool(prefSyncedCustomerPointsEnabledKey, pointsEnabled);
      } catch (_) {}
    }
  }

  /// Reads whether Customer Credits payment option is enabled in POS (default true).
  Future<bool> getCustomerCreditsEnabled() async {
    final val = await _getSyncedBoolFeature(
      sqliteKey: 'customer_credits_enabled',
      syncedSqliteKey: 'synced_customer_credits_enabled',
      prefKey: prefCustomerCreditsEnabledKey,
      syncedPrefKey: prefSyncedCustomerCreditsEnabledKey,
      settingsMapKey: 'customer_credits_enabled',
      fallback: true,
    );
    _cachedCustomerCreditsEnabled = val;
    return val;
  }

  /// Reads whether Customer Points payment option is enabled in POS (default true).
  Future<bool> getCustomerPointsEnabled() async {
    final val = await _getSyncedBoolFeature(
      sqliteKey: 'customer_points_enabled',
      syncedSqliteKey: 'synced_customer_points_enabled',
      prefKey: prefCustomerPointsEnabledKey,
      syncedPrefKey: prefSyncedCustomerPointsEnabledKey,
      settingsMapKey: 'customer_points_enabled',
      fallback: true,
    );
    _cachedCustomerPointsEnabled = val;
    return val;
  }

  Future<void> _persistSalesCommissionEnabledLocal(
    bool enabled, {
    SharedPreferences? prefsOverride,
  }) async {
    _cachedSalesCommissionEnabled = enabled;
    final strVal = enabled ? 'true' : 'false';
    await _setSqliteValue('sales_commission_enabled', strVal);
    await _setSqliteValue('synced_sales_commission_enabled', strVal);
    SharedPreferences? prefs = prefsOverride;
    if (prefs == null) {
      try {
        prefs = await SharedPreferences.getInstance();
      } catch (_) {}
    }
    try {
      await prefs?.setBool(prefSalesCommissionEnabledKey, enabled);
      await prefs?.setBool(prefSyncedSalesCommissionEnabledKey, enabled);
    } catch (_) {}
  }

  /// Reads whether Sales Commission module is enabled for the business (default false).
  Future<bool> getSalesCommissionEnabled() async {
    final val = await _getSyncedBoolFeature(
      sqliteKey: 'sales_commission_enabled',
      syncedSqliteKey: 'synced_sales_commission_enabled',
      prefKey: prefSalesCommissionEnabledKey,
      syncedPrefKey: prefSyncedSalesCommissionEnabledKey,
      settingsMapKey: 'sales_commission_enabled',
      fallback: false,
    );
    _cachedSalesCommissionEnabled = val;
    return val;
  }

  Future<void> _persistProductBasedTaxLocal({
    bool? allowed,
    bool? enabled,
    String? taxMode,
    SharedPreferences? prefsOverride,
  }) async {
    final nextAllowed = allowed ?? _cachedProductBasedTaxAllowed;
    final nextRawEnabled = enabled ?? _cachedProductBasedTaxEnabled;
    final nextEffectiveEnabled = nextAllowed && nextRawEnabled;
    final nextMode = (taxMode != null && taxMode.trim().isNotEmpty)
        ? taxMode.trim()
        : deriveTaxMode(
            activeTaxGroup: _cachedActiveTaxGroup,
            productBasedTaxAllowed: nextAllowed,
            productBasedTaxEnabled: nextEffectiveEnabled,
          );

    _cachedProductBasedTaxAllowed = nextAllowed;
    _cachedProductBasedTaxEnabled = nextEffectiveEnabled;
    _cachedTaxMode = nextMode;
    productBasedTaxAllowedNotifier.value = nextAllowed;
    productBasedTaxEnabledNotifier.value = nextEffectiveEnabled;
    taxModeNotifier.value = nextMode;

    await _setSqliteValue(_sqliteProductTaxAllowedKey, nextAllowed ? 'true' : 'false');
    await _setSqliteValue(_sqliteProductTaxEnabledKey, nextEffectiveEnabled ? 'true' : 'false');
    await _setSqliteValue('synced_$_sqliteProductTaxEnabledKey', nextEffectiveEnabled ? 'true' : 'false');
    await _setSqliteValue(_sqliteTaxModeKey, nextMode);

    SharedPreferences? prefs = prefsOverride;
    if (prefs == null) {
      try {
        prefs = await SharedPreferences.getInstance();
      } catch (_) {}
    }
    try {
      await prefs?.setBool(prefProductBasedTaxAllowedKey, nextAllowed);
      await prefs?.setBool(prefSyncedProductBasedTaxAllowedKey, nextAllowed);
      await prefs?.setBool(prefProductBasedTaxEnabledKey, nextEffectiveEnabled);
      await prefs?.setBool(prefSyncedProductBasedTaxEnabledKey, nextEffectiveEnabled);
      await prefs?.setString(prefTaxModeKey, nextMode);
    } catch (_) {}
  }

  Future<bool> getProductBasedTaxAllowed() async {
    final sqliteVal = await _getSqliteValue(_sqliteProductTaxAllowedKey);
    if (sqliteVal != null) {
      final parsed = _parseBoolSetting(sqliteVal, fallback: false);
      _cachedProductBasedTaxAllowed = parsed;
      productBasedTaxAllowedNotifier.value = parsed;
      return parsed;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(prefSyncedProductBasedTaxAllowedKey)) {
        final parsed = prefs.getBool(prefSyncedProductBasedTaxAllowedKey) ?? false;
        _cachedProductBasedTaxAllowed = parsed;
        productBasedTaxAllowedNotifier.value = parsed;
        return parsed;
      }
    } catch (_) {}
    final modFallback = BusinessModuleService.instance.isProductTaxEnabled();
    _cachedProductBasedTaxAllowed = modFallback;
    productBasedTaxAllowedNotifier.value = modFallback;
    return modFallback;
  }

  Future<bool> getProductBasedTaxEnabled() async {
    final allowed = await getProductBasedTaxAllowed();
    if (!allowed) {
      _cachedProductBasedTaxEnabled = false;
      productBasedTaxEnabledNotifier.value = false;
      return false;
    }
    final val = await _getSyncedBoolFeature(
      sqliteKey: _sqliteProductTaxEnabledKey,
      syncedSqliteKey: 'synced_$_sqliteProductTaxEnabledKey',
      prefKey: prefProductBasedTaxEnabledKey,
      syncedPrefKey: prefSyncedProductBasedTaxEnabledKey,
      settingsMapKey: 'product_based_tax_enabled',
      fallback: false,
    );
    _cachedProductBasedTaxEnabled = allowed && val;
    productBasedTaxEnabledNotifier.value = _cachedProductBasedTaxEnabled;
    _cachedTaxMode = deriveTaxMode(
      activeTaxGroup: _cachedActiveTaxGroup,
      productBasedTaxAllowed: allowed,
      productBasedTaxEnabled: _cachedProductBasedTaxEnabled,
    );
    taxModeNotifier.value = _cachedTaxMode;
    return _cachedProductBasedTaxEnabled;
  }

  Future<String> getTaxMode() async {
    final sqliteMode = await _getSqliteValue(_sqliteTaxModeKey);
    if (sqliteMode != null && sqliteMode.trim().isNotEmpty) {
      _cachedTaxMode = sqliteMode.trim();
      taxModeNotifier.value = _cachedTaxMode;
      return _cachedTaxMode;
    }
    final enabled = await getProductBasedTaxEnabled();
    final mode = deriveTaxMode(
      activeTaxGroup: _cachedActiveTaxGroup,
      productBasedTaxAllowed: _cachedProductBasedTaxAllowed,
      productBasedTaxEnabled: enabled,
    );
    _cachedTaxMode = mode;
    taxModeNotifier.value = mode;
    return mode;
  }

  Future<Map<String, dynamic>> setProductBasedTaxEnabled(bool enabled) async {
    if (AppModeController.instance.isOfflineMode) {
      await _persistProductBasedTaxLocal(enabled: enabled);
      syncRevision.value++;
      return {
        'success': true,
        'offline_mode': true,
        'message': 'Saved locally (Offline Mode).',
      };
    }

    try {
      final bId = await _resolveBusinessId();
      final locId = LocationService.instance.currentLocationId;
      final uri = Uri.parse('${AppConstants.baseUrl}/api/settings');
      final response = await client
          .post(
            uri,
            headers: await _headers(isJson: true),
            body: jsonEncode({
              if (bId.isNotEmpty) 'business_id': bId,
              if (locId != null && locId > 0) 'location_id': locId,
              'setting_key': 'product_based_tax_enabled',
              'setting_value': enabled ? 'true' : 'false',
            }),
          )
          .timeout(const Duration(seconds: 10));

      final res = ApiErrorHelper.fromHttpResponse(response);
      if (res['success'] == true) {
        final effective = _parseBoolSetting(res['value'], fallback: enabled);
        await _persistProductBasedTaxLocal(
          allowed: true,
          enabled: effective,
        );
        syncRevision.value++;
      }
      return res;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Get show print QR icon in cart setting (defaults to true) from local data (SQLite/SharedPreferences)
  Future<bool> getShowPrintQrInCart() async {
    // 1. Try SQLite first
    final sqliteVal = await _getSqliteValue('show_print_qr_cart');
    if (sqliteVal != null) {
      return sqliteVal == 'true' || sqliteVal == '1';
    }

    // 2. Try SharedPreferences
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(prefShowPrintQrCartKey)) {
        return prefs.getBool(prefShowPrintQrCartKey) ?? true;
      }
    } catch (_) {}

    return true;
  }

  /// Save show print QR icon in cart setting
  Future<bool> setShowPrintQrInCart(bool enabled) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefShowPrintQrCartKey, enabled);
      await _setSqliteValue('show_print_qr_cart', enabled ? 'true' : 'false');

      final res = await _postSettingKeyWithStatus(
        'show_print_qr_cart',
        enabled ? 'true' : 'false',
      );
      syncRevision.value++;
      return res['success'] == true;
    } catch (_) {
      syncRevision.value++;
      return true; // Local preference succeeded
    }
  }

  /// Save Smart Ordering base web URL
  Future<bool> setSmartOrderingBaseUrl(String url) async {
    final res = await _postSettingKeyWithStatus('smart_ordering_base_url', url.trim());
    if (res['success'] == true) {
      await _setSqliteValue('smart_ordering_base_url', url.trim());
      syncRevision.value++;
      return true;
    }
    return false;
  }

  /// Saves all Smart Ordering & Customer Settings keys with explicit error classification.
  Future<Map<String, dynamic>> saveSmartOrderingSettings({
    required bool registerWithPassword,
    required String smartOrderingUrl,
    required bool showPrintQrInCart,
  }) async {
    final regStr = registerWithPassword ? 'true' : 'false';
    await _setSqliteValue('register_with_password', regStr);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('register_with_password', registerWithPassword);
      await prefs.setBool(prefShowPrintQrCartKey, showPrintQrInCart);
    } catch (_) {}

    final resPass = await _postSettingKeyWithStatus('register_with_password', regStr);
    if (resPass['success'] != true) return resPass;

    final resUrl = await _postSettingKeyWithStatus(
      'smart_ordering_base_url',
      smartOrderingUrl.trim(),
    );
    if (resUrl['success'] != true) return resUrl;
    await _setSqliteValue('smart_ordering_base_url', smartOrderingUrl.trim());

    final resQr = await _postSettingKeyWithStatus(
      'show_print_qr_cart',
      showPrintQrInCart ? 'true' : 'false',
    );
    if (resQr['success'] != true) return resQr;
    await _setSqliteValue('show_print_qr_cart', showPrintQrInCart ? 'true' : 'false');

    syncRevision.value++;
    return {
      'success': true,
      'message': 'Smart Ordering settings saved successfully.',
    };
  }

  /// Normalizes a raw QR Order Type value (`0` = Dynamic QR, `1` = Static QR).
  /// Defaults to `0` (Dynamic QR).
  static int normalizeQrOrderType(dynamic raw) {
    if (raw == null) return kQrOrderTypeDynamic;
    if (raw == true || raw == 1) return kQrOrderTypeStatic;
    final s = raw.toString().trim().toLowerCase();
    if (s == '1' || s == 'static' || s == 'static_qr' || s == 'true') {
      return kQrOrderTypeStatic;
    }
    return kQrOrderTypeDynamic;
  }

  /// Reads the synced QR Order Type (`0` = Dynamic QR, `1` = Static QR) from
  /// local storage (SQLite / SharedPreferences) without making a network request.
  /// Defaults to `0` (Dynamic QR).
  Future<int> getQrOrderType() async {
    final sqliteVal =
        await _getSqliteValue('synced_qr_order_type') ??
        await _getSqliteValue('qr_order_type');
    if (sqliteVal != null && sqliteVal.trim().isNotEmpty) {
      return normalizeQrOrderType(sqliteVal);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(prefSyncedQrOrderTypeKey)) {
        final val = prefs.getInt(prefSyncedQrOrderTypeKey);
        if (val != null) return normalizeQrOrderType(val);
      }
      if (prefs.containsKey(prefQrOrderTypeKey)) {
        final val = prefs.getInt(prefQrOrderTypeKey);
        if (val != null) return normalizeQrOrderType(val);
      }
    } catch (_) {}

    return kQrOrderTypeDynamic;
  }

  /// Resolves the current logged-in business ID dynamically without hardcoding.
  static Future<String> resolveCurrentBusinessId() async {
    try {
      final user = await AuthService.instance.getStoredUser();
      if (user?.businessId != null && user!.businessId.trim().isNotEmpty) {
        return user.businessId.trim();
      }
    } catch (_) {}
    try {
      final fpBiz = FloorPlanState.instance.currentBusinessId;
      if (fpBiz.isNotEmpty) return fpBiz.trim();
    } catch (_) {}
    try {
      final bmBiz = BusinessModuleService.instance.currentConfig.businessId;
      if (bmBiz.isNotEmpty) return bmBiz.trim();
    } catch (_) {}
    return '';
  }

  /// Builds a complete Smart Ordering URL with dynamic business_id (and optional location_id).
  static String buildSmartOrderingUrl({
    String baseUrl = AppConstants.dynamicQrBaseUrl,
    String? mode,
    int? tableId,
    String? businessId,
    int? locationId,
    String? token,
  }) {
    final cleanBase = normalizeSmartOrderingBaseUrl(baseUrl);
    final params = <String>[];
    if (tableId != null) {
      params.add('tableId=$tableId');
    } else if (mode != null && mode.isNotEmpty) {
      params.add(mode);
    }
    if (businessId != null && businessId.trim().isNotEmpty) {
      params.add('business_id=${Uri.encodeComponent(businessId.trim())}');
    }
    if (locationId != null && locationId > 0) {
      params.add('location_id=$locationId');
    }
    if (token != null && token.trim().isNotEmpty) {
      params.add('token=${Uri.encodeComponent(token.trim())}');
    }
    final query = params.isNotEmpty ? '?${params.join('&')}' : '';
    return '$cleanBase/$query';
  }

  /// Builds the business/location-specific Delivery Partner website URL:
  /// `https://smart-ordering.iqpos.in/delivery-partner/<business_id>/<location_id>`.
  static String buildDeliveryPartnerUrl({
    String baseUrl = AppConstants.dynamicQrBaseUrl,
    required String businessId,
    int? locationId,
  }) {
    final cleanBase = normalizeSmartOrderingBaseUrl(baseUrl);
    final encodedBiz = Uri.encodeComponent(businessId.trim());
    if (encodedBiz.isEmpty) {
      return '$cleanBase/delivery-partner';
    }
    if (locationId != null && locationId > 0) {
      return '$cleanBase/delivery-partner/$encodedBiz/$locationId';
    }
    return '$cleanBase/delivery-partner/$encodedBiz';
  }

  /// Fetch static table QR details from backend with dynamic business_id
  Future<Map<String, dynamic>?> getTableQR(int tableId, {String? businessId}) async {
    try {
      final effectiveBiz = (businessId != null && businessId.trim().isNotEmpty)
          ? businessId.trim()
          : await resolveCurrentBusinessId();
      final locId = LocationService.instance.currentLocationId;
      final qParts = <String>[
        if (effectiveBiz.isNotEmpty) 'business_id=${Uri.encodeComponent(effectiveBiz)}',
        if (locId != null && locId > 0) 'location_id=$locId',
      ];
      final qStr = qParts.isNotEmpty ? '?${qParts.join('&')}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/tables/$tableId/qr$qStr');
      final headers = await _headers();
      if (effectiveBiz.isNotEmpty) headers['X-Business-Id'] = effectiveBiz;
      final response = await client.get(uri, headers: headers).timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (_) {}
    return null;
  }

  /// Generates a brand-new unique Dynamic QR token and ordering URL for a Dine-In table.
  Future<Map<String, dynamic>?> createDynamicTableQR(
    int tableId, {
    String? businessId,
    int? orderId,
    String? baseUrl,
  }) async {
    try {
      final effectiveBiz = (businessId != null && businessId.trim().isNotEmpty)
          ? businessId.trim()
          : await resolveCurrentBusinessId();
      final bizParam = effectiveBiz.isNotEmpty ? '?business_id=${Uri.encodeComponent(effectiveBiz)}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/tables/$tableId/dynamic-qr$bizParam');
      final headers = await _headers(isJson: true);
      if (effectiveBiz.isNotEmpty) {
        headers['X-Business-Id'] = effectiveBiz;
      }

      final trimmedBase = baseUrl?.trim().replaceAll(RegExp(r'/+$'), '') ?? '';
      final effectiveBaseUrl = trimmedBase.isNotEmpty
          ? trimmedBase
          : await getDynamicQrBaseUrl();

      final payload = <String, dynamic>{
        if (effectiveBiz.isNotEmpty) 'business_id': effectiveBiz,
        'order_id': ?orderId,
        if (effectiveBaseUrl.isNotEmpty) 'base_url': effectiveBaseUrl,
      };

      final response = await client
          .post(uri, headers: headers, body: jsonEncode(payload))
          .timeout(const Duration(seconds: 10));

      return ApiErrorHelper.fromHttpResponse(response);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Fetch Smart Ordering QR details (Takeaway or Sign Up) from backend with dynamic business_id
  Future<Map<String, dynamic>?> getSmartOrderQR({String mode = 'takeaway', String? businessId}) async {
    final effectiveBiz = (businessId != null && businessId.trim().isNotEmpty)
        ? businessId.trim()
        : await resolveCurrentBusinessId();
    final locId = LocationService.instance.currentLocationId;
    final bizParam = effectiveBiz.isNotEmpty ? '&business_id=${Uri.encodeComponent(effectiveBiz)}' : '';
    final locParam = (locId != null && locId > 0) ? '&location_id=$locId' : '';
    final reqHeaders = await _headers();
    if (effectiveBiz.isNotEmpty) reqHeaders['X-Business-Id'] = effectiveBiz;

    try {
      final uri = Uri.parse('${AppConstants.baseUrl}/api/smart-order/qr?mode=$mode$bizParam$locParam');
      final response = await client.get(uri, headers: reqHeaders).timeout(const Duration(seconds: 4));
      if (response.statusCode == 200) {
        return jsonDecode(response.body) as Map<String, dynamic>;
      }
    } catch (_) {}

    // Fallback to localhost:5000 if configured baseUrl is unreachable
    if (!AppConstants.baseUrl.contains('localhost:5000') && !AppConstants.baseUrl.contains('127.0.0.1:5000')) {
      try {
        final localUri = Uri.parse('http://localhost:5000/api/smart-order/qr?mode=$mode$bizParam$locParam');
        final response = await client.get(localUri, headers: reqHeaders).timeout(const Duration(seconds: 3));
        if (response.statusCode == 200) {
          return jsonDecode(response.body) as Map<String, dynamic>;
        }
      } catch (_) {}
    }
    return null;
  }

  /// Filters payment method maps using backend semantics (`is_enabled` and `available_in`).
  static List<Map<String, dynamic>> filterPaymentMethods(
    List<Map<String, dynamic>> methods, {
    bool enabledOnly = false,
    String? channel,
  }) {
    final normalizedChannel = channel?.trim().toLowerCase();

    final filtered = methods.where((raw) {
      if (enabledOnly && raw.containsKey('is_enabled') && raw['is_enabled'] != null) {
        final v = raw['is_enabled'];
        if (v is bool) {
          if (!v) return false;
        } else if (v is num) {
          if (v == 0) return false;
        } else {
          final s = v.toString().trim().toLowerCase();
          if (s == '0' || s == 'false') return false;
        }
      }

      if (normalizedChannel != null && normalizedChannel.isNotEmpty) {
        final available =
            (raw['available_in']?.toString().trim().toLowerCase() ?? 'both');
        if (normalizedChannel == 'pos') {
          if (available != 'pos' && available != 'both') return false;
        } else if (normalizedChannel == 'smart_ordering' ||
            normalizedChannel == 'smart ordering' ||
            normalizedChannel == 'smartordering') {
          if (available != 'smart ordering' &&
              available != 'smart_ordering' &&
              available != 'both') {
            return false;
          }
        } else if (normalizedChannel == 'both' || normalizedChannel == 'all') {
          if (available != 'both') return false;
        }
      }

      return true;
    }).map((m) => Map<String, dynamic>.from(m)).toList();

    filtered.sort((a, b) {
      final orderA = AppConstants.parseInt(a['display_order'], 0);
      final orderB = AppConstants.parseInt(b['display_order'], 0);
      if (orderA != orderB) return orderA.compareTo(orderB);
      final idA = AppConstants.parseInt(a['id'], 0);
      final idB = AppConstants.parseInt(b['id'], 0);
      return idA.compareTo(idB);
    });

    return filtered;
  }

  /// Returns true when payment methods have been synced into SharedPreferences.
  Future<bool> hasSyncedPaymentMethods({bool posOnly = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (posOnly && prefs.containsKey(prefSyncedPosPaymentMethodsKey)) {
        return true;
      }
      if (prefs.containsKey(prefSyncedPaymentMethodsKey)) {
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Persists the full payment methods list and derived POS subset into SharedPreferences.
  Future<void> saveSyncedPaymentMethods(List<Map<String, dynamic>> methods) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefSyncedPaymentMethodsKey, jsonEncode(methods));
      final posMethods = filterPaymentMethods(
        methods,
        enabledOnly: true,
        channel: 'pos',
      );
      await prefs.setString(
        prefSyncedPosPaymentMethodsKey,
        jsonEncode(posMethods),
      );
    } catch (e) {
      debugPrint('SyncSettings: saveSyncedPaymentMethods warning: $e');
    }
  }

  /// Persists the enabled POS payment methods list into SharedPreferences.
  Future<void> saveSyncedPosPaymentMethods(
    List<Map<String, dynamic>> posMethods,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefSyncedPosPaymentMethodsKey,
        jsonEncode(posMethods),
      );
    } catch (e) {
      debugPrint('SyncSettings: saveSyncedPosPaymentMethods warning: $e');
    }
  }

  /// Reads payment methods from SharedPreferences, applying [enabledOnly] and [channel] filters.
  Future<List<Map<String, dynamic>>> getLocalPaymentMethods({
    bool enabledOnly = false,
    String? channel,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final normalizedChannel = channel?.trim().toLowerCase();

      if (enabledOnly && normalizedChannel == 'pos') {
        final rawPos = prefs.getString(prefSyncedPosPaymentMethodsKey);
        if (rawPos != null && rawPos.isNotEmpty) {
          final decoded = jsonDecode(rawPos) as List<dynamic>;
          return filterPaymentMethods(
            decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList(),
            enabledOnly: true,
            channel: 'pos',
          );
        }
      }

      final rawAll = prefs.getString(prefSyncedPaymentMethodsKey);
      if (rawAll != null && rawAll.isNotEmpty) {
        final decoded = jsonDecode(rawAll) as List<dynamic>;
        return filterPaymentMethods(
          decoded.map((e) => Map<String, dynamic>.from(e as Map)).toList(),
          enabledOnly: enabledOnly,
          channel: channel,
        );
      }
    } catch (e) {
      debugPrint('SyncSettings: getLocalPaymentMethods failed: $e');
    }
    return [];
  }

  /// Get list of payment methods (reads SharedPreferences first when synced, unless [forceRefresh] is true).
  Future<List<Map<String, dynamic>>> getPaymentMethods({
    bool enabledOnly = false,
    String? channel,
    bool forceRefresh = false,
  }) async {
    final normalizedChannel = channel?.trim().toLowerCase();
    final posOnly = enabledOnly && normalizedChannel == 'pos';

    if ((!forceRefresh || AppModeController.instance.isOfflineMode) &&
        await hasSyncedPaymentMethods(posOnly: posOnly)) {
      return getLocalPaymentMethods(
        enabledOnly: enabledOnly,
        channel: channel,
      );
    }

    if (AppModeController.instance.isOfflineMode) {
      return getLocalPaymentMethods(
        enabledOnly: enabledOnly,
        channel: channel,
      );
    }

    final res = await fetchPaymentMethodsWithStatus(
      enabledOnly: enabledOnly,
      channel: channel,
    );
    final methods = List<Map<String, dynamic>>.from(
      res['payment_methods'] as List<dynamic>? ?? const [],
    );
    if (res['success'] == true) {
      if (posOnly) {
        await saveSyncedPosPaymentMethods(methods);
      } else if (!enabledOnly &&
          (normalizedChannel == null || normalizedChannel.isEmpty)) {
        await saveSyncedPaymentMethods(methods);
      }
    }
    return methods;
  }

  /// Fetches payment methods along with explicit success/error metadata so UI
  /// dialogs can distinguish network failures from empty Admin Panel configs.
  Future<Map<String, dynamic>> fetchPaymentMethodsWithStatus({
    bool enabledOnly = false,
    String? channel,
  }) async {
    if (AppModeController.instance.isOfflineMode) {
      final localMethods = await getLocalPaymentMethods(
        enabledOnly: enabledOnly,
        channel: channel,
      );
      return {
        'success': true,
        'offline': true,
        'payment_methods': localMethods,
      };
    }
    try {
      final bId = await _resolveBusinessId();
      final params = <String>[
        if (bId.isNotEmpty) 'business_id=${Uri.encodeQueryComponent(bId)}',
        if (enabledOnly) 'enabled_only=true',
        if (channel != null && channel.trim().isNotEmpty)
          'channel=${Uri.encodeQueryComponent(channel.trim())}',
      ];
      final query = params.isEmpty ? '' : '?${params.join('&')}';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/payment-methods$query');
      final response = await client
          .get(uri, headers: await _headers())
          .timeout(const Duration(seconds: 10));
      if (response.statusCode == 200) {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        if (body['success'] == true && body['payment_methods'] is List) {
          return {
            'success': true,
            'payment_methods': List<Map<String, dynamic>>.from(
              body['payment_methods'] as List,
            ),
          };
        }
        return {
          'success': false,
          'payment_methods': <Map<String, dynamic>>[],
          'message': body['message']?.toString() ??
              'Invalid response from payment methods endpoint.',
        };
      }
      return {
        'success': false,
        'payment_methods': <Map<String, dynamic>>[],
        'offline': false,
        'errorType': 'api_error',
        'message': ApiErrorHelper.somethingWentWrongMessage,
      };
    } catch (e) {
      return ApiErrorHelper.fromException(
        e,
        extra: {'payment_methods': <Map<String, dynamic>>[]},
      );
    }
  }

  /// Toggle payment method enable/disable and update local SharedPreferences cache.
  Future<bool> togglePaymentMethod(int id, bool isEnabled) async {
    if (AppModeController.instance.isOfflineMode) return false;
    try {
      final uri = Uri.parse('${AppConstants.baseUrl}/api/payment-methods/$id/toggle');
      final response = await client.put(
        uri,
        headers: await _headers(isJson: true),
        body: jsonEncode({if ((await _resolveBusinessId()).isNotEmpty) 'business_id': await _resolveBusinessId(), 'is_enabled': isEnabled}),
      ).timeout(const Duration(seconds: 10));
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (body['success'] == true) {
        try {
          final prefs = await SharedPreferences.getInstance();
          final rawAll = prefs.getString(prefSyncedPaymentMethodsKey);
          if (rawAll != null && rawAll.isNotEmpty) {
            final all = (jsonDecode(rawAll) as List<dynamic>)
                .map((e) => Map<String, dynamic>.from(e as Map))
                .toList();
            for (final item in all) {
              if (AppConstants.parseInt(item['id']) == id) {
                item['is_enabled'] = isEnabled ? 1 : 0;
              }
            }
            await saveSyncedPaymentMethods(all);
          } else {
            final rawPos = prefs.getString(prefSyncedPosPaymentMethodsKey);
            if (rawPos != null && rawPos.isNotEmpty) {
              final pos = (jsonDecode(rawPos) as List<dynamic>)
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .toList();
              if (!isEnabled) {
                pos.removeWhere((m) => AppConstants.parseInt(m['id']) == id);
                await saveSyncedPosPaymentMethods(pos);
              }
            }
          }
        } catch (_) {}
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  // ══════════════════════════════════════════════════
  //  SYNC SETTINGS — SharedPreferences + SQLite local copies of
  //  Taxes, Floors, Tables, and Payment Types
  // ══════════════════════════════════════════════════

  /// Fetches Tables, Taxes, Floors, and Payment Types from the unified
  /// Sync Settings API (`/api/settings/sync`) and stores them in SharedPreferences
  /// (plus SQLite/FloorPlanState for local reads across the app).
  ///
  /// Concurrent calls share the same in-flight request so duplicate network calls
  /// are avoided.
  Future<Map<String, dynamic>> syncSettings({int? shiftId}) {
    final existing = _syncInFlight;
    if (existing != null) return existing;

    final future = _performSyncSettings(shiftId: shiftId);
    _syncInFlight = future;
    future.whenComplete(() {
      if (identical(_syncInFlight, future)) {
        _syncInFlight = null;
      }
    });
    return future;
  }

  Future<Map<String, dynamic>> _performSyncSettings({int? shiftId}) async {
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Settings sync is disabled in Offline Mode.',
      };
    }
    double? tax;
    bool? roundOffEnabled;
    String? roundOffType;
    double? roundOffValue;
    int? pointsValue;
    double? pointsMinOrderAmount;
    double? pointsRedeemAmount;
    bool? customerCreditsEnabled;
    bool? customerPointsEnabled;
    bool? salesCommissionEnabled;
    bool? productBasedTaxAllowed;
    bool? productBasedTaxEnabled;
    String? syncedTaxMode;
    int? kdsSyncWindowMinutes;
    bool? directCloseTicket;
    bool? pendingTrainEnabled;
    int? pendingTrainIntervalSeconds;
    int? pendingTrainSpeed;
    int? qrOrderType;
    Map<String, dynamic>? settingsObj;
    List<FloorModel>? floors;
    List<TableModel>? tables;
    List<Map<String, dynamic>>? paymentMethods;
    List<Map<String, dynamic>>? lanPrinters;
    List<TaxItemModel>? syncedTaxes;
    List<TaxGroupModel>? syncedTaxGroups;
    TaxGroupModel? syncedActiveTaxGroup;
    int? syncedActiveTaxGroupId;
    bool hasActiveTaxGroupField = false;
    String? syncedAtRaw;
    final errors = <String>[];
    var hasOfflineError = false;
    var useLegacyFallback = false;

    void recordFailureResponse(http.Response response) {
      final parsed = ApiErrorHelper.fromHttpResponse(response);
      final msg = parsed['message']?.toString().trim() ?? '';
      errors.add(msg.isNotEmpty ? msg : ApiErrorHelper.somethingWentWrongMessage);
    }

    void recordException(Object error) {
      if (ApiErrorHelper.isOfflineException(error)) {
        hasOfflineError = true;
        errors.add(ApiErrorHelper.internetUnavailableMessage);
      } else {
        errors.add(ApiErrorHelper.somethingWentWrongMessage);
      }
    }

    // ── 1. Unified Sync Endpoint ───────────────────────────────────
    try {
      final bId = await _resolveBusinessId();
      final locId = LocationService.instance.currentLocationId;
      final termId = TerminalService.instance.current?.id;
      final qParts = <String>[
        if (bId.isNotEmpty) 'business_id=${Uri.encodeComponent(bId)}',
        if (locId != null && locId > 0) 'location_id=$locId',
        if (termId != null && termId > 0) 'terminal_id=$termId',
      ];
      final q = qParts.isNotEmpty ? '?${qParts.join('&')}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}${AppConstants.syncSettingsEndpoint}$q');
      final response = await client
          .get(uri, headers: await _headers())
          .timeout(const Duration(seconds: 15));

      if (response.statusCode == 200) {
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        if (body['success'] == true) {
          syncedAtRaw = body['synced_at']?.toString();
          if (body['settings'] is Map) {
            settingsObj = Map<String, dynamic>.from(body['settings'] as Map);
          }

          if (body['tax_percentage'] != null) {
            tax = double.tryParse(body['tax_percentage'].toString()) ??
                AppConstants.parseDouble(body['tax_percentage'], 0.0);
          } else if (settingsObj != null) {
            final taxStr = settingsObj['tax_percentage']?.toString() ?? '0.0';
            tax = double.tryParse(taxStr) ?? 0.0;
          }

          // Round-Off Configuration from sync endpoint
          if (body['round_off_enabled'] != null) {
            roundOffEnabled = body['round_off_enabled'] == true ||
                body['round_off_enabled'] == 'true' ||
                body['round_off_enabled'] == '1';
          } else if (settingsObj != null && settingsObj['round_off_enabled'] != null) {
            roundOffEnabled = settingsObj['round_off_enabled'] == true ||
                settingsObj['round_off_enabled'] == 'true' ||
                settingsObj['round_off_enabled'] == '1';
          }

          if (body['round_off_type'] != null) {
            roundOffType = body['round_off_type'].toString();
          } else if (settingsObj != null && settingsObj['round_off_type'] != null) {
            roundOffType = settingsObj['round_off_type'].toString();
          }

          if (body['round_off_value'] != null) {
            roundOffValue = double.tryParse(body['round_off_value'].toString());
          } else if (settingsObj != null && settingsObj['round_off_value'] != null) {
            roundOffValue = double.tryParse(settingsObj['round_off_value'].toString());
          }

          // Customer Points Configuration from sync endpoint
          final rawPtsVal = body['points_value'] ?? settingsObj?['points_value'];
          if (rawPtsVal != null) {
            final parsed = int.tryParse(rawPtsVal.toString().trim());
            if (parsed != null && parsed >= 0) pointsValue = parsed;
          }
          final rawMinAmt =
              body['points_min_order_amount'] ?? settingsObj?['points_min_order_amount'];
          if (rawMinAmt != null) {
            final parsed = double.tryParse(rawMinAmt.toString().trim());
            if (parsed != null && parsed >= 0) pointsMinOrderAmount = _round2(parsed);
          }
          final rawRedeemAmt =
              body['points_redeem_amount'] ?? settingsObj?['points_redeem_amount'];
          if (rawRedeemAmt != null) {
            final parsed = double.tryParse(rawRedeemAmt.toString().trim());
            if (parsed != null && parsed > 0) pointsRedeemAmount = _round2(parsed);
          }

          if (body.containsKey('customer_credits_enabled') ||
              (settingsObj != null && settingsObj.containsKey('customer_credits_enabled'))) {
            customerCreditsEnabled = _parseBoolSetting(
              body['customer_credits_enabled'] ?? settingsObj?['customer_credits_enabled'],
              fallback: true,
            );
          }
          if (body.containsKey('customer_points_enabled') ||
              (settingsObj != null && settingsObj.containsKey('customer_points_enabled'))) {
            customerPointsEnabled = _parseBoolSetting(
              body['customer_points_enabled'] ?? settingsObj?['customer_points_enabled'],
              fallback: true,
            );
          }
          if (body.containsKey('sales_commission_enabled') ||
              body.containsKey('is_commission_enabled') ||
              (settingsObj != null && settingsObj.containsKey('sales_commission_enabled'))) {
            salesCommissionEnabled = _parseBoolSetting(
              body['sales_commission_enabled'] ??
                  body['is_commission_enabled'] ??
                  settingsObj?['sales_commission_enabled'],
              fallback: false,
            );
          }
          if (body.containsKey('kds_sync_window_minutes') ||
              (settingsObj != null && settingsObj.containsKey('kds_sync_window_minutes'))) {
            final rawWin = body['kds_sync_window_minutes'] ?? settingsObj?['kds_sync_window_minutes'];
            final parsedWin = int.tryParse(rawWin?.toString().trim() ?? '');
            if (parsedWin != null && parsedWin >= 0) kdsSyncWindowMinutes = parsedWin;
          }
          if (body.containsKey('direct_close_ticket') ||
              (settingsObj != null && settingsObj.containsKey('direct_close_ticket'))) {
            directCloseTicket = _parseBoolSetting(
              body['direct_close_ticket'] ?? settingsObj?['direct_close_ticket'],
              fallback: true,
            );
          }
          if (body.containsKey('pending_emergency_train_enabled') ||
              (settingsObj != null &&
                  settingsObj.containsKey('pending_emergency_train_enabled'))) {
            pendingTrainEnabled = _parseBoolSetting(
              body['pending_emergency_train_enabled'] ??
                  settingsObj?['pending_emergency_train_enabled'],
              fallback: false,
            );
          }
          if (body.containsKey('pending_emergency_train_interval_seconds') ||
              (settingsObj != null &&
                  settingsObj.containsKey(
                    'pending_emergency_train_interval_seconds',
                  ))) {
            final rawInt = body['pending_emergency_train_interval_seconds'] ??
                settingsObj?['pending_emergency_train_interval_seconds'];
            final parsedInt = int.tryParse(rawInt?.toString().trim() ?? '');
            if (parsedInt != null &&
                parsedInt >= minPendingEmergencyTrainIntervalSeconds) {
              pendingTrainIntervalSeconds = parsedInt.clamp(
                minPendingEmergencyTrainIntervalSeconds,
                maxPendingEmergencyTrainIntervalSeconds,
              );
            }
          }
          if (body.containsKey('pending_emergency_train_speed') ||
              (settingsObj != null &&
                  settingsObj.containsKey('pending_emergency_train_speed'))) {
            final rawSpeed = body['pending_emergency_train_speed'] ??
                settingsObj?['pending_emergency_train_speed'];
            final parsedSpeed = int.tryParse(rawSpeed?.toString().trim() ?? '');
            if (parsedSpeed != null) {
              pendingTrainSpeed = parsedSpeed.clamp(
                minPendingEmergencyTrainSpeed,
                maxPendingEmergencyTrainSpeed,
              );
            }
          }

          if (body['floors'] is List) {
            floors = (body['floors'] as List<dynamic>)
                .map((item) => FloorModel.fromJson(Map<String, dynamic>.from(item as Map)))
                .toList();
          }

          if (body['tables'] is List) {
            tables = (body['tables'] as List<dynamic>)
                .map((item) => TableModel.fromJson(Map<String, dynamic>.from(item as Map)))
                .toList();
          }

          if (body['payment_methods'] is List) {
            paymentMethods = (body['payment_methods'] as List<dynamic>)
                .map((item) => Map<String, dynamic>.from(item as Map))
                .toList();
          }

          if (body['lan_printers'] is List) {
            lanPrinters = (body['lan_printers'] as List<dynamic>)
                .map((item) => Map<String, dynamic>.from(item as Map))
                .toList();
          }

          if (body['taxes'] is List) {
            syncedTaxes = (body['taxes'] as List<dynamic>)
                .whereType<Map>()
                .map((item) => TaxItemModel.fromJson(Map<String, dynamic>.from(item)))
                .toList();
          }

          if (body['tax_groups'] is List) {
            syncedTaxGroups = (body['tax_groups'] as List<dynamic>)
                .whereType<Map>()
                .map((item) => TaxGroupModel.fromJson(Map<String, dynamic>.from(item)))
                .toList();
          }

          if (body.containsKey('active_tax_group_id') ||
              (settingsObj != null && settingsObj.containsKey('active_tax_group_id'))) {
            hasActiveTaxGroupField = true;
            final rawActiveId = body['active_tax_group_id'] ?? settingsObj?['active_tax_group_id'];
            final parsedActiveId = int.tryParse(rawActiveId?.toString() ?? '');
            syncedActiveTaxGroupId = (parsedActiveId != null && parsedActiveId > 0) ? parsedActiveId : null;
          }

          if (body['active_tax_group'] is Map) {
            hasActiveTaxGroupField = true;
            syncedActiveTaxGroup = TaxGroupModel.fromJson(
              Map<String, dynamic>.from(body['active_tax_group'] as Map),
            );
            syncedActiveTaxGroupId ??= syncedActiveTaxGroup.id > 0 ? syncedActiveTaxGroup.id : null;
          }

          if (body.containsKey('product_based_tax_allowed')) {
            productBasedTaxAllowed = _parseBoolSetting(
              body['product_based_tax_allowed'],
              fallback: false,
            );
          }
          if (body.containsKey('product_based_tax_enabled') ||
              (settingsObj != null && settingsObj.containsKey('product_based_tax_enabled'))) {
            productBasedTaxEnabled = _parseBoolSetting(
              body['product_based_tax_enabled'] ?? settingsObj?['product_based_tax_enabled'],
              fallback: false,
            );
          }
          if (body['tax_mode'] != null && body['tax_mode'].toString().trim().isNotEmpty) {
            syncedTaxMode = body['tax_mode'].toString().trim();
          }

          final rawOrderType = body['order_type'] ??
              body['qr_order_type'] ??
              settingsObj?['qr_order_type'];
          if (rawOrderType != null) {
            qrOrderType = normalizeQrOrderType(rawOrderType);
          }
        } else {
          final msg = body['message']?.toString().trim() ?? '';
          errors.add((msg.isNotEmpty && !ApiErrorHelper.isTechnicalErrorMessage(msg))
              ? msg
              : ApiErrorHelper.somethingWentWrongMessage);
        }
      } else if (response.statusCode == 404) {
        useLegacyFallback = true;
      } else {
        recordFailureResponse(response);
      }
    } catch (e) {
      recordException(e);
      debugPrint('SyncSettings: unified sync fetch failed: $e');
    }

    // ── 2. Fallback for legacy backends or partial test mocks ──────
    if (errors.isEmpty && (useLegacyFallback || tax == null)) {
      try {
        final bId = await _resolveBusinessId();
        final q = bId.isNotEmpty ? '?business_id=${Uri.encodeComponent(bId)}' : '';
        final uri = Uri.parse('${AppConstants.baseUrl}/api/settings$q');
        final response = await client
            .get(uri, headers: await _headers())
            .timeout(const Duration(seconds: 10));

        if (response.statusCode == 200) {
          final body = jsonDecode(response.body) as Map<String, dynamic>;
          if (body['success'] == true) {
            final s = body['settings'] is Map
                ? Map<String, dynamic>.from(body['settings'] as Map)
                : <String, dynamic>{};
            settingsObj ??= s;
            final taxStr = s['tax_percentage']?.toString() ?? '0.0';
            tax = double.tryParse(taxStr) ?? 0.0;
            final rawOt = body['order_type'] ??
                body['qr_order_type'] ??
                s['qr_order_type'];
            if (qrOrderType == null && rawOt != null) {
              qrOrderType = normalizeQrOrderType(rawOt);
            }
            if (pointsValue == null) {
              final rawPv = body['points_value'] ?? s['points_value'];
              final parsed = rawPv != null ? int.tryParse(rawPv.toString().trim()) : null;
              if (parsed != null && parsed >= 0) pointsValue = parsed;
            }
            if (pointsMinOrderAmount == null) {
              final rawMin = body['points_min_order_amount'] ?? s['points_min_order_amount'];
              final parsed = rawMin != null ? double.tryParse(rawMin.toString().trim()) : null;
              if (parsed != null && parsed >= 0) pointsMinOrderAmount = _round2(parsed);
            }
            if (pointsRedeemAmount == null) {
              final rawRed = body['points_redeem_amount'] ?? s['points_redeem_amount'];
              final parsed = rawRed != null ? double.tryParse(rawRed.toString().trim()) : null;
              if (parsed != null && parsed > 0) pointsRedeemAmount = _round2(parsed);
            }
            if (customerCreditsEnabled == null &&
                (body.containsKey('customer_credits_enabled') ||
                    s.containsKey('customer_credits_enabled'))) {
              customerCreditsEnabled = _parseBoolSetting(
                body['customer_credits_enabled'] ?? s['customer_credits_enabled'],
                fallback: true,
              );
            }
            if (customerPointsEnabled == null &&
                (body.containsKey('customer_points_enabled') ||
                    s.containsKey('customer_points_enabled'))) {
              customerPointsEnabled = _parseBoolSetting(
                body['customer_points_enabled'] ?? s['customer_points_enabled'],
                fallback: true,
              );
            }
            if (salesCommissionEnabled == null &&
                (body.containsKey('sales_commission_enabled') ||
                    body.containsKey('is_commission_enabled') ||
                    s.containsKey('sales_commission_enabled'))) {
              salesCommissionEnabled = _parseBoolSetting(
                body['sales_commission_enabled'] ??
                    body['is_commission_enabled'] ??
                    s['sales_commission_enabled'],
                fallback: false,
              );
            }
            if (kdsSyncWindowMinutes == null &&
                (body.containsKey('kds_sync_window_minutes') ||
                    s.containsKey('kds_sync_window_minutes'))) {
              final rawWin = body['kds_sync_window_minutes'] ?? s['kds_sync_window_minutes'];
              final parsedWin = int.tryParse(rawWin?.toString().trim() ?? '');
              if (parsedWin != null && parsedWin >= 0) kdsSyncWindowMinutes = parsedWin;
            }
            if (directCloseTicket == null &&
                (body.containsKey('direct_close_ticket') ||
                    s.containsKey('direct_close_ticket'))) {
              directCloseTicket = _parseBoolSetting(
                body['direct_close_ticket'] ?? s['direct_close_ticket'],
                fallback: true,
              );
            }
            if (pendingTrainEnabled == null &&
                (body.containsKey('pending_emergency_train_enabled') ||
                    s.containsKey('pending_emergency_train_enabled'))) {
              pendingTrainEnabled = _parseBoolSetting(
                body['pending_emergency_train_enabled'] ??
                    s['pending_emergency_train_enabled'],
                fallback: false,
              );
            }
            if (pendingTrainIntervalSeconds == null &&
                (body.containsKey('pending_emergency_train_interval_seconds') ||
                    s.containsKey(
                      'pending_emergency_train_interval_seconds',
                    ))) {
              final rawInt = body['pending_emergency_train_interval_seconds'] ??
                  s['pending_emergency_train_interval_seconds'];
              final parsedInt = int.tryParse(rawInt?.toString().trim() ?? '');
              if (parsedInt != null &&
                  parsedInt >= minPendingEmergencyTrainIntervalSeconds) {
                pendingTrainIntervalSeconds = parsedInt.clamp(
                  minPendingEmergencyTrainIntervalSeconds,
                  maxPendingEmergencyTrainIntervalSeconds,
                );
              }
            }
            if (pendingTrainSpeed == null &&
                (body.containsKey('pending_emergency_train_speed') ||
                    s.containsKey('pending_emergency_train_speed'))) {
              final rawSpeed = body['pending_emergency_train_speed'] ??
                  s['pending_emergency_train_speed'];
              final parsedSpeed =
                  int.tryParse(rawSpeed?.toString().trim() ?? '');
              if (parsedSpeed != null) {
                pendingTrainSpeed = parsedSpeed.clamp(
                  minPendingEmergencyTrainSpeed,
                  maxPendingEmergencyTrainSpeed,
                );
              }
            }
          } else {
            final msg = body['message']?.toString().trim() ?? '';
            errors.add((msg.isNotEmpty && !ApiErrorHelper.isTechnicalErrorMessage(msg))
                ? msg
                : ApiErrorHelper.somethingWentWrongMessage);
          }
        } else {
          recordFailureResponse(response);
        }
      } catch (e) {
        recordException(e);
        debugPrint('SyncSettings: tax fetch failed: $e');
      }
    }

    if (errors.isEmpty && (useLegacyFallback || floors == null)) {
      try {
        final bId = await _resolveBusinessId();
        final q = bId.isNotEmpty ? '?business_id=${Uri.encodeComponent(bId)}' : '';
        final uri = Uri.parse('${AppConstants.baseUrl}/api/floors$q');
        final response = await client
            .get(uri, headers: await _headers())
            .timeout(const Duration(seconds: 10));

        if (response.statusCode == 200) {
          final body = jsonDecode(response.body) as Map<String, dynamic>;
          if (body['success'] == true) {
            final rawList = body['floors'] as List<dynamic>? ?? [];
            floors = rawList
                .map((item) => FloorModel.fromJson(Map<String, dynamic>.from(item as Map)))
                .toList();
          } else {
            final msg = body['message']?.toString().trim() ?? '';
            errors.add((msg.isNotEmpty && !ApiErrorHelper.isTechnicalErrorMessage(msg))
                ? msg
                : ApiErrorHelper.somethingWentWrongMessage);
          }
        } else {
          recordFailureResponse(response);
        }
      } catch (e) {
        recordException(e);
        debugPrint('SyncSettings: floors fetch failed: $e');
      }
    }

    if (errors.isEmpty && (useLegacyFallback || tables == null)) {
      try {
        final bId = await _resolveBusinessId();
        final q = bId.isNotEmpty ? '?business_id=${Uri.encodeComponent(bId)}' : '';
        final uri = Uri.parse('${AppConstants.baseUrl}/api/tables$q');
        final response = await client
            .get(uri, headers: await _headers())
            .timeout(const Duration(seconds: 10));

        if (response.statusCode == 200) {
          final body = jsonDecode(response.body) as Map<String, dynamic>;
          if (body['success'] == true) {
            final rawList = body['tables'] as List<dynamic>? ?? [];
            tables = rawList
                .map((item) => TableModel.fromJson(Map<String, dynamic>.from(item as Map)))
                .toList();
          } else {
            final msg = body['message']?.toString().trim() ?? '';
            errors.add((msg.isNotEmpty && !ApiErrorHelper.isTechnicalErrorMessage(msg))
                ? msg
                : ApiErrorHelper.somethingWentWrongMessage);
          }
        } else {
          recordFailureResponse(response);
        }
      } catch (e) {
        recordException(e);
        debugPrint('SyncSettings: tables fetch failed: $e');
      }
    }

    if (errors.isEmpty && (useLegacyFallback || paymentMethods == null)) {
      try {
        final bId = await _resolveBusinessId();
        final q = bId.isNotEmpty ? '?business_id=${Uri.encodeComponent(bId)}' : '';
        final uri = Uri.parse('${AppConstants.baseUrl}/api/payment-methods$q');
        final response = await client
            .get(uri, headers: await _headers())
            .timeout(const Duration(seconds: 10));

        if (response.statusCode == 200) {
          final body = jsonDecode(response.body) as Map<String, dynamic>;
          if (body['success'] == true) {
            final rawList = body['payment_methods'] as List<dynamic>? ?? [];
            paymentMethods = rawList
                .map((item) => Map<String, dynamic>.from(item as Map))
                .toList();
          } else {
            final msg = body['message']?.toString().trim() ?? '';
            errors.add((msg.isNotEmpty && !ApiErrorHelper.isTechnicalErrorMessage(msg))
                ? msg
                : ApiErrorHelper.somethingWentWrongMessage);
          }
        } else {
          recordFailureResponse(response);
        }
      } catch (e) {
        recordException(e);
        debugPrint('SyncSettings: payment methods fetch failed: $e');
      }
    }

    if (errors.isEmpty && (useLegacyFallback || lanPrinters == null)) {
      try {
        final bId = await _resolveBusinessId();
        final locId = LocationService.instance.currentLocationId;
        final qParts = <String>[
          if (bId.isNotEmpty) 'business_id=${Uri.encodeComponent(bId)}',
          if (locId != null && locId > 0) 'location_id=$locId',
        ];
        final q = qParts.isNotEmpty ? '?${qParts.join('&')}' : '';
        final uri = Uri.parse('${AppConstants.baseUrl}${AppConstants.printersEndpoint}$q');
        final response = await client
            .get(uri, headers: await _headers())
            .timeout(const Duration(seconds: 10));

        if (response.statusCode == 200) {
          final body = jsonDecode(response.body) as Map<String, dynamic>;
          if (body['success'] == true && body['printers'] is List) {
            lanPrinters = (body['printers'] as List<dynamic>)
                .map((item) => Map<String, dynamic>.from(item as Map))
                .toList();
          }
        }
      } catch (e) {
        debugPrint('SyncSettings: lan printers fetch failed: $e');
      }
    }

    // ── 3. Persist to SharedPreferences, SQLite, & FloorPlanState ──
    final nowIso = (syncedAtRaw != null && DateTime.tryParse(syncedAtRaw) != null)
        ? syncedAtRaw
        : DateTime.now().toIso8601String();

    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}

    if (settingsObj != null) {
      await _setSqliteValue('synced_settings_json', jsonEncode(settingsObj));
      try {
        await prefs?.setString(prefSyncedSettingsJsonKey, jsonEncode(settingsObj));
      } catch (_) {}
      if (settingsObj.containsKey('view_orders_mode')) {
        final mode = settingsObj['view_orders_mode']?.toString();
        if (mode == kViewOrdersModeIndividual || mode == kViewOrdersModeCommon) {
          _cachedViewOrdersMode = mode!;
          await _setSqliteValue('view_orders_mode', mode);
          try {
            await prefs?.setString(prefViewOrdersModeKey, mode);
          } catch (_) {}
        }
      }
      if (settingsObj.containsKey('show_print_qr_cart')) {
        final val = settingsObj['show_print_qr_cart']?.toString();
        final boolVal = val == 'true' || val == '1';
        await _setSqliteValue('show_print_qr_cart', boolVal ? 'true' : 'false');
        try {
          await prefs?.setBool(prefShowPrintQrCartKey, boolVal);
        } catch (_) {}
      }
      if (settingsObj.containsKey('register_with_password')) {
        final val = settingsObj['register_with_password']?.toString();
        final boolVal = val == 'true' || val == '1';
        await _setSqliteValue('register_with_password', boolVal ? 'true' : 'false');
        try {
          await prefs?.setBool('register_with_password', boolVal);
        } catch (_) {}
      }
      if (settingsObj.containsKey('smart_ordering_base_url')) {
        final val = settingsObj['smart_ordering_base_url']?.toString();
        if (val != null && val.isNotEmpty) {
          await _setSqliteValue('smart_ordering_base_url', val);
          try {
            await prefs?.setString('smart_ordering_base_url', val);
          } catch (_) {}
        }
      }
    }

    if (tax != null) {
      await _setSqliteValue('tax_percentage', tax.toString());
      await _setSqliteValue('synced_tax_percentage', tax.toString());
      try {
        await prefs?.setDouble(prefTaxKey, tax);
        await prefs?.setDouble(prefSyncedTaxKey, tax);
      } catch (_) {}
    }

    if (syncedTaxes != null) {
      await saveLocalTaxes(syncedTaxes);
    }

    if (syncedTaxGroups != null) {
      await saveLocalTaxGroups(syncedTaxGroups);
    }

    if (syncedActiveTaxGroup != null) {
      await saveLocalActiveTaxGroup(syncedActiveTaxGroup);
    } else if (hasActiveTaxGroupField) {
      if (syncedActiveTaxGroupId != null && syncedActiveTaxGroupId > 0) {
        final matchedGroup = getTaxGroupByIdSync(syncedActiveTaxGroupId);
        await saveLocalActiveTaxGroup(matchedGroup);
      } else {
        await saveLocalActiveTaxGroup(null);
      }
    } else if (syncedTaxGroups != null && _cachedActiveTaxGroup != null) {
      final refreshed = getTaxGroupByIdSync(_cachedActiveTaxGroup!.id);
      await saveLocalActiveTaxGroup(refreshed);
    }

    if (productBasedTaxAllowed != null ||
        productBasedTaxEnabled != null ||
        syncedTaxMode != null) {
      await _persistProductBasedTaxLocal(
        allowed: productBasedTaxAllowed,
        enabled: productBasedTaxEnabled,
        taxMode: syncedTaxMode,
        prefsOverride: prefs,
      );
    } else {
      await getProductBasedTaxEnabled();
    }

    if (floors != null) {
      await saveFloorsToSqlite(floors);
      await saveLocalFloors(floors);
    }

    if (tables != null) {
      await saveLocalTables(tables);
    }

    if (floors != null && tables != null) {
      try {
        await FloorPlanState.instance.applySyncedFloorPlan(
          floors: floors,
          tables: tables,
          syncedAt: DateTime.tryParse(nowIso) ?? DateTime.now(),
        );
      } catch (_) {}
    }

    if (paymentMethods != null) {
      await saveSyncedPaymentMethods(paymentMethods);
    }

    if (roundOffEnabled != null) {
      final valStr = roundOffEnabled ? 'true' : 'false';
      await _setSqliteValue('round_off_enabled', valStr);
      await _setSqliteValue('synced_round_off_enabled', valStr);
      try {
        await prefs?.setBool(prefRoundOffEnabledKey, roundOffEnabled);
        await prefs?.setBool(prefSyncedRoundOffEnabledKey, roundOffEnabled);
      } catch (_) {}
    }

    if (roundOffType != null && roundOffType.isNotEmpty) {
      await _setSqliteValue('round_off_type', roundOffType);
      await _setSqliteValue('synced_round_off_type', roundOffType);
      try {
        await prefs?.setString(prefRoundOffTypeKey, roundOffType);
        await prefs?.setString(prefSyncedRoundOffTypeKey, roundOffType);
      } catch (_) {}
    }

    if (roundOffValue != null && roundOffValue > 0) {
      final valStr = roundOffValue.toStringAsFixed(2);
      await _setSqliteValue('round_off_value', valStr);
      await _setSqliteValue('synced_round_off_value', valStr);
      try {
        await prefs?.setDouble(prefRoundOffValueKey, roundOffValue);
        await prefs?.setDouble(prefSyncedRoundOffValueKey, roundOffValue);
      } catch (_) {}
    }

    if (lanPrinters != null) {
      await PrinterService.instance.applyServerLanPrinters(lanPrinters);
      await _setSqliteValue('synced_lan_printer_count', lanPrinters.length.toString());
      try {
        await prefs?.setInt(prefSyncedLanPrinterCountKey, lanPrinters.length);
      } catch (_) {}
    }

    if (qrOrderType != null) {
      final otStr = qrOrderType.toString();
      await _setSqliteValue('qr_order_type', otStr);
      await _setSqliteValue('synced_qr_order_type', otStr);
      try {
        await prefs?.setInt(prefQrOrderTypeKey, qrOrderType);
        await prefs?.setInt(prefSyncedQrOrderTypeKey, qrOrderType);
      } catch (_) {}
    }

    final hasSyncedPoints = pointsValue != null ||
        pointsMinOrderAmount != null ||
        pointsRedeemAmount != null;
    if (hasSyncedPoints) {
      final currentPts = await getPointsSettings();
      await _persistPointsLocal(
        pointsValue: pointsValue ?? currentPts.pointsValue,
        minOrderAmount: pointsMinOrderAmount ?? currentPts.minOrderAmount,
        redeemAmount: pointsRedeemAmount ?? currentPts.redeemAmount,
        prefsOverride: prefs,
      );
    }

    final hasSyncedCustomerToggles =
        customerCreditsEnabled != null || customerPointsEnabled != null;
    if (hasSyncedCustomerToggles) {
      await _persistCustomerFeatureTogglesLocal(
        creditsEnabled: customerCreditsEnabled,
        pointsEnabled: customerPointsEnabled,
        prefsOverride: prefs,
      );
    }
    if (customerCreditsEnabled == null) {
      _cachedCustomerCreditsEnabled = await getCustomerCreditsEnabled();
    }
    if (customerPointsEnabled == null) {
      _cachedCustomerPointsEnabled = await getCustomerPointsEnabled();
    }
    if (salesCommissionEnabled != null) {
      await _persistSalesCommissionEnabledLocal(
        salesCommissionEnabled,
        prefsOverride: prefs,
      );
    } else {
      _cachedSalesCommissionEnabled = await getSalesCommissionEnabled();
    }
    if (kdsSyncWindowMinutes != null) {
      await _persistKdsSyncWindowMinutesLocal(
        kdsSyncWindowMinutes,
        prefsOverride: prefs,
      );
    } else {
      _cachedKdsSyncWindowMinutes = await getKdsSyncWindowMinutes();
    }
    if (directCloseTicket != null) {
      await _persistDirectCloseTicketLocal(
        directCloseTicket,
        prefsOverride: prefs,
      );
    } else {
      _cachedDirectCloseTicket = await getDirectCloseTicket();
    }
    if (pendingTrainEnabled != null) {
      await _persistPendingEmergencyTrainEnabledLocal(
        pendingTrainEnabled,
        prefsOverride: prefs,
      );
    } else {
      await getPendingEmergencyTrainEnabled();
    }
    if (pendingTrainIntervalSeconds != null) {
      await _persistPendingEmergencyTrainIntervalLocal(
        pendingTrainIntervalSeconds,
        prefsOverride: prefs,
      );
    } else {
      await getPendingEmergencyTrainIntervalSeconds();
    }
    if (pendingTrainSpeed != null) {
      await _persistPendingEmergencyTrainSpeedLocal(
        pendingTrainSpeed,
        prefsOverride: prefs,
      );
    } else {
      await getPendingEmergencyTrainSpeed();
    }

    final persistedAny = tax != null ||
        syncedTaxes != null ||
        syncedTaxGroups != null ||
        hasActiveTaxGroupField ||
        syncedActiveTaxGroup != null ||
        floors != null ||
        tables != null ||
        paymentMethods != null ||
        lanPrinters != null ||
        qrOrderType != null ||
        roundOffEnabled != null ||
        roundOffType != null ||
        roundOffValue != null ||
        hasSyncedPoints ||
        hasSyncedCustomerToggles ||
        salesCommissionEnabled != null ||
        productBasedTaxAllowed != null ||
        productBasedTaxEnabled != null;
    if (persistedAny) {
      await _setSqliteValue('synced_settings_at', nowIso);
      try {
        await prefs?.setString(prefSyncedSettingsAt, nowIso);
        if (shiftId != null && shiftId > 0) {
          await prefs?.setInt(prefSyncedShiftIdKey, shiftId);
        }
      } catch (_) {}

      if (floors != null && tables != null) {
        try {
          if (FloorPlanState.instance.isReady) {
            await FloorPlanState.instance.applySyncedFloorPlan(
              floors: floors,
              tables: tables,
              syncedAt: DateTime.tryParse(nowIso),
            );
          } else {
            await FloorPlanState.instance.persistSyncedFloorPlan(
              floors: floors,
              tables: tables,
              syncedAt: DateTime.tryParse(nowIso),
            );
          }
        } catch (e) {
          debugPrint('SyncSettings: FloorPlanState hydration warning: $e');
        }
      }

      syncRevision.value++;
    }

    final success = errors.isEmpty;
    return {
      'success': success,
      'offline': hasOfflineError,
      if (!success) 'errorType': hasOfflineError ? 'offline' : 'api_error',
      'message': success ? null : errors.toSet().join('; '),
      'tax': tax,
      'taxCount': syncedTaxes?.length ?? _cachedTaxes.length,
      'taxGroupCount': syncedTaxGroups?.length ?? _cachedTaxGroups.length,
      'activeTaxGroupId': _cachedActiveTaxGroup?.id,
      'activeTaxGroup': _cachedActiveTaxGroup,
      'floorCount': floors?.length,
      'tableCount': tables?.length,
      'paymentMethodCount': paymentMethods?.length,
      'lanPrinterCount': lanPrinters?.length,
      'order_type': qrOrderType,
      'qrOrderType': qrOrderType,
      'pointsValue': _cachedPointsValue,
      'pointsMinOrderAmount': _cachedPointsMinOrderAmount,
      'pointsRedeemAmount': _cachedPointsRedeemAmount,
      'customerCreditsEnabled': _cachedCustomerCreditsEnabled,
      'customerPointsEnabled': _cachedCustomerPointsEnabled,
      'salesCommissionEnabled': _cachedSalesCommissionEnabled,
      'productBasedTaxAllowed': _cachedProductBasedTaxAllowed,
      'productBasedTaxEnabled': productBasedTaxEnabledSync,
      'taxMode': _cachedTaxMode,
    };
  }

  Future<void> _ensureMultiTaxTables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS taxes (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        percentage REAL NOT NULL DEFAULT 0.0,
        status TEXT NOT NULL DEFAULT 'Active'
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS tax_groups (
        id INTEGER PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT,
        status TEXT NOT NULL DEFAULT 'Active',
        total_percentage REAL NOT NULL DEFAULT 0.0,
        taxes_json TEXT NOT NULL DEFAULT '[]'
      )
    ''');
  }

  /// Replaces synced individual taxes in local SQLite, SharedPreferences, and memory cache.
  Future<void> saveLocalTaxes(List<TaxItemModel> items) async {
    final activeList = items.where((t) => t.status != 'Inactive').toList();
    _cachedTaxes = List.unmodifiable(activeList);
    taxesNotifier.value = _cachedTaxes;

    final encoded = jsonEncode(activeList.map((t) => t.toJson()).toList());
    await _setSqliteValue(_sqliteTaxesKey, encoded);

    try {
      final db = await _getSqliteDb();
      if (db != null) {
        await _ensureMultiTaxTables(db);
        await db.transaction((txn) async {
          await txn.delete('taxes');
          for (final t in activeList) {
            if (t.id != null) {
              await txn.insert(
                'taxes',
                {
                  'id': t.id,
                  'name': t.name,
                  'percentage': t.percentage,
                  'status': t.status,
                },
                conflictAlgorithm: ConflictAlgorithm.replace,
              );
            }
          }
        });
      }
    } catch (e) {
      debugPrint('SettingsService saveLocalTaxes SQLite error: $e');
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefTaxesJsonKey, encoded);
    } catch (_) {}
  }

  /// Replaces synced tax groups in local SQLite, SharedPreferences, and memory cache.
  Future<void> saveLocalTaxGroups(List<TaxGroupModel> groups) async {
    final activeList = groups.where((g) => g.status != 'Inactive').toList();
    _cachedTaxGroups = List.unmodifiable(activeList);
    taxGroupsNotifier.value = _cachedTaxGroups;
    if (_cachedActiveTaxGroup != null) {
      final refreshed = getTaxGroupByIdSync(_cachedActiveTaxGroup!.id);
      if (refreshed != null && refreshed.taxes.isNotEmpty) {
        _cachedActiveTaxGroup = refreshed;
        activeTaxGroupNotifier.value = refreshed;
      } else {
        await saveLocalActiveTaxGroup(null);
      }
    }

    final encoded = jsonEncode(activeList.map((g) => g.toJson()).toList());
    await _setSqliteValue(_sqliteTaxGroupsKey, encoded);

    try {
      final db = await _getSqliteDb();
      if (db != null) {
        await _ensureMultiTaxTables(db);
        await db.transaction((txn) async {
          await txn.delete('tax_groups');
          for (final g in activeList) {
            await txn.insert(
              'tax_groups',
              {
                'id': g.id,
                'name': g.name,
                'description': g.description,
                'status': g.status,
                'total_percentage': g.totalPercentage,
                'taxes_json': jsonEncode(g.taxes.map((t) => t.toJson()).toList()),
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        });
      }
    } catch (e) {
      debugPrint('SettingsService saveLocalTaxGroups SQLite error: $e');
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefTaxGroupsJsonKey, encoded);
    } catch (_) {}
  }

  /// Loads synced individual taxes from local SQLite or SharedPreferences into cache.
  Future<List<TaxItemModel>> getLocalTaxes({bool forceReload = false}) async {
    if (!forceReload && _cachedTaxes.isNotEmpty) return _cachedTaxes;

    try {
      final db = await _getSqliteDb();
      if (db != null) {
        await _ensureMultiTaxTables(db);
        final rows = await db.query('taxes', orderBy: 'id ASC');
        if (rows.isNotEmpty) {
          final parsed = rows.map((r) => TaxItemModel.fromJson(Map<String, dynamic>.from(r))).toList();
          _cachedTaxes = List.unmodifiable(parsed);
          taxesNotifier.value = _cachedTaxes;
          return _cachedTaxes;
        }
      }
    } catch (_) {}

    final sqliteJson = await _getSqliteValue(_sqliteTaxesKey);
    final raw = sqliteJson ?? await (() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        return prefs.getString(prefTaxesJsonKey);
      } catch (_) {
        return null;
      }
    })();

    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw);
        if (list is List) {
          final parsed = list
              .whereType<Map>()
              .map((e) => TaxItemModel.fromJson(Map<String, dynamic>.from(e)))
              .toList();
          _cachedTaxes = List.unmodifiable(parsed);
          taxesNotifier.value = _cachedTaxes;
          return _cachedTaxes;
        }
      } catch (_) {}
    }

    _cachedTaxes = const [];
    taxesNotifier.value = _cachedTaxes;
    return _cachedTaxes;
  }

  /// Loads synced tax groups from local SQLite or SharedPreferences into cache.
  Future<List<TaxGroupModel>> getLocalTaxGroups({bool forceReload = false}) async {
    if (!forceReload && _cachedTaxGroups.isNotEmpty) return _cachedTaxGroups;

    try {
      final db = await _getSqliteDb();
      if (db != null) {
        await _ensureMultiTaxTables(db);
        final rows = await db.query('tax_groups', orderBy: 'id ASC');
        if (rows.isNotEmpty) {
          final parsed = rows.map((r) {
            final rawTaxesStr = r['taxes_json']?.toString() ?? '[]';
            dynamic decodedTaxes = const [];
            try {
              decodedTaxes = jsonDecode(rawTaxesStr);
            } catch (_) {}
            return TaxGroupModel.fromJson({
              'id': r['id'],
              'name': r['name'],
              'description': r['description'],
              'status': r['status'],
              'total_percentage': r['total_percentage'],
              'taxes': decodedTaxes,
            });
          }).toList();
          _cachedTaxGroups = List.unmodifiable(parsed);
          taxGroupsNotifier.value = _cachedTaxGroups;
          return _cachedTaxGroups;
        }
      }
    } catch (_) {}

    final sqliteJson = await _getSqliteValue(_sqliteTaxGroupsKey);
    final raw = sqliteJson ?? await (() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        return prefs.getString(prefTaxGroupsJsonKey);
      } catch (_) {
        return null;
      }
    })();

    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw);
        if (list is List) {
          final parsed = list
              .whereType<Map>()
              .map((e) => TaxGroupModel.fromJson(Map<String, dynamic>.from(e)))
              .toList();
          _cachedTaxGroups = List.unmodifiable(parsed);
          taxGroupsNotifier.value = _cachedTaxGroups;
          return _cachedTaxGroups;
        }
      } catch (_) {}
    }

    _cachedTaxGroups = const [];
    taxGroupsNotifier.value = _cachedTaxGroups;
    return _cachedTaxGroups;
  }

  Future<void> ensureMultiTaxCacheLoaded() async {
    await getLocalTaxes(forceReload: true);
    await getLocalTaxGroups(forceReload: true);
    await getLocalActiveTaxGroup(forceReload: true);
  }

  /// Synchronously looks up a synced Tax Group by ID from in-memory cache.
  TaxGroupModel? getTaxGroupByIdSync(int? taxGroupId) {
    if (taxGroupId == null || taxGroupId <= 0) return null;
    for (final g in _cachedTaxGroups) {
      if (g.id == taxGroupId) return g;
    }
    return null;
  }

  /// Persists the business-level active Cart Tax Group (or clears it when null).
  Future<void> saveLocalActiveTaxGroup(TaxGroupModel? group) async {
    final effectiveGroup =
        (group != null && group.status != 'Inactive' && group.taxes.isNotEmpty)
            ? group
            : null;
    _cachedActiveTaxGroup = effectiveGroup;
    activeTaxGroupNotifier.value = effectiveGroup;

    final idStr = effectiveGroup != null ? effectiveGroup.id.toString() : '';
    final jsonStr = effectiveGroup != null ? jsonEncode(effectiveGroup.toJson()) : '';
    await _setSqliteValue(_sqliteActiveTaxGroupIdKey, idStr);
    await _setSqliteValue(_sqliteActiveTaxGroupJsonKey, jsonStr);

    try {
      final prefs = await SharedPreferences.getInstance();
      if (effectiveGroup != null) {
        await prefs.setInt(prefActiveTaxGroupIdKey, effectiveGroup.id);
        await prefs.setString(prefActiveTaxGroupJsonKey, jsonStr);
      } else {
        await prefs.remove(prefActiveTaxGroupIdKey);
        await prefs.remove(prefActiveTaxGroupJsonKey);
      }
    } catch (_) {}
  }

  /// Loads the business/cart active Tax Group from SQLite or SharedPreferences.
  Future<TaxGroupModel?> getLocalActiveTaxGroup({bool forceReload = false}) async {
    if (!forceReload && _cachedActiveTaxGroup != null) {
      return _cachedActiveTaxGroup;
    }

    final sqliteJson = await _getSqliteValue(_sqliteActiveTaxGroupJsonKey);
    String? rawJson = sqliteJson;
    if (rawJson == null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        rawJson = prefs.getString(prefActiveTaxGroupJsonKey);
      } catch (_) {}
    }

    if (rawJson != null && rawJson.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawJson);
        if (decoded is Map) {
          final parsed = TaxGroupModel.fromJson(Map<String, dynamic>.from(decoded));
          if (parsed.status != 'Inactive' && parsed.taxes.isNotEmpty) {
            _cachedActiveTaxGroup = parsed;
            activeTaxGroupNotifier.value = parsed;
            return _cachedActiveTaxGroup;
          }
        }
      } catch (_) {}
    }

    final sqliteId = await _getSqliteValue(_sqliteActiveTaxGroupIdKey);
    int? activeId = int.tryParse(sqliteId ?? '');
    if (activeId == null) {
      try {
        final prefs = await SharedPreferences.getInstance();
        activeId = prefs.getInt(prefActiveTaxGroupIdKey);
      } catch (_) {}
    }

    if (activeId != null && activeId > 0) {
      if (_cachedTaxGroups.isEmpty) {
        await getLocalTaxGroups(forceReload: true);
      }
      final matched = getTaxGroupByIdSync(activeId);
      if (matched != null && matched.status != 'Inactive') {
        _cachedActiveTaxGroup = matched;
        activeTaxGroupNotifier.value = matched;
        return _cachedActiveTaxGroup;
      }
    }

    _cachedActiveTaxGroup = null;
    activeTaxGroupNotifier.value = null;
    return null;
  }

  /// Synchronously returns the cached business/cart Active Tax Group.
  TaxGroupModel? getActiveTaxGroupSync() => _cachedActiveTaxGroup;

  /// Returns the most recently synced LAN printer count from local storage.
  Future<int?> getSyncedLanPrinterCount() async {
    final sqliteVal = await _getSqliteValue('synced_lan_printer_count');
    if (sqliteVal != null) {
      final parsed = int.tryParse(sqliteVal);
      if (parsed != null) return parsed;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getInt(prefSyncedLanPrinterCountKey);
    } catch (_) {
      return null;
    }
  }

  /// Returns the most recently synced tax percentage from local storage.
  ///
  /// Falls back to 0.0 when no sync or tax save has ever been run.
  Future<double> getLocalTax() async {
    final sqliteVal =
        await _getSqliteValue('synced_tax_percentage') ??
        await _getSqliteValue('tax_percentage');
    if (sqliteVal != null) {
      final tax = double.tryParse(sqliteVal);
      if (tax != null) return tax;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getDouble(prefSyncedTaxKey) ??
          prefs.getDouble(prefTaxKey) ??
          0.0;
    } catch (_) {
      return 0.0;
    }
  }

  /// Returns the synced settings key/value map stored in SharedPreferences/SQLite.
  Future<Map<String, dynamic>> getLocalSettingsMap() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefSyncedSettingsJsonKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      }
    } catch (_) {}

    final sqliteVal = await _getSqliteValue('synced_settings_json');
    if (sqliteVal != null && sqliteVal.isNotEmpty) {
      try {
        final decoded = jsonDecode(sqliteVal);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    return {};
  }

  /// Returns true when floors have been stored in SharedPreferences.
  Future<bool> hasSyncedFloors() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.containsKey(prefSyncedFloorsKey);
    } catch (_) {
      return false;
    }
  }

  /// Replaces the floors stored in SharedPreferences.
  Future<void> saveLocalFloors(List<FloorModel> floors) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefSyncedFloorsKey,
        jsonEncode(floors.map((f) => f.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('SyncSettings: saveLocalFloors warning: $e');
    }
  }

  Future<void> upsertLocalFloor(FloorModel floor) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!prefs.containsKey(prefSyncedFloorsKey)) return;
      final existing = await getLocalFloors();
      final idx = existing.indexWhere((f) => f.id == floor.id);
      if (idx == -1) {
        existing.add(floor);
      } else {
        existing[idx] = floor;
      }
      await saveLocalFloors(existing);
    } catch (_) {}
  }

  Future<void> updateLocalFloorName(int id, String name) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!prefs.containsKey(prefSyncedFloorsKey)) return;
      final existing = await getLocalFloors();
      final idx = existing.indexWhere((f) => f.id == id);
      if (idx == -1) return;
      final old = existing[idx];
      existing[idx] = FloorModel(
        id: old.id,
        name: name,
        tableCount: old.tableCount,
        createdAt: old.createdAt,
      );
      await saveLocalFloors(existing);
    } catch (_) {}
  }

  Future<void> removeLocalFloor(int id) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(prefSyncedFloorsKey)) {
        final existing = await getLocalFloors();
        existing.removeWhere((f) => f.id == id);
        await saveLocalFloors(existing);
      }
      await removeLocalTablesForFloor(id);
    } catch (_) {}
  }

  /// Returns the floors stored by the last [syncSettings] call from SharedPreferences
  /// (falling back to SQLite when SharedPreferences does not hold a synced list).
  Future<List<FloorModel>> getLocalFloors() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(prefSyncedFloorsKey)) {
        final raw = prefs.getString(prefSyncedFloorsKey);
        if (raw == null || raw.isEmpty) return [];
        final list = jsonDecode(raw) as List<dynamic>;
        return list
            .map((item) => FloorModel.fromJson(Map<String, dynamic>.from(item as Map)))
            .toList();
      }
    } catch (e) {
      debugPrint('SyncSettings: getLocalFloors failed: $e');
    }

    final sqliteFloors = await getFloorsFromSqlite();
    if (sqliteFloors.isNotEmpty) return sqliteFloors;
    return [];
  }

  /// Returns true when tables have been stored in SharedPreferences.
  Future<bool> hasSyncedTables() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.containsKey(prefSyncedTablesKey);
    } catch (_) {
      return false;
    }
  }

  Future<T> _enqueueTablePrefsWrite<T>(Future<T> Function() action) {
    final prev = _tablePrefsTail;
    final completer = Completer<T>();
    late final Future<void> nextTail;
    final Future<T> run = prev == null
        ? Future<T>.sync(action)
        : prev.catchError((_) {}).then((_) => action());
    nextTail = run.then((result) {
      if (!completer.isCompleted) completer.complete(result);
    }, onError: (Object err, StackTrace st) {
      if (!completer.isCompleted) completer.completeError(err, st);
    }).whenComplete(() {
      if (identical(_tablePrefsTail, nextTail)) {
        _tablePrefsTail = null;
      }
    });
    _tablePrefsTail = nextTail;
    return completer.future;
  }

  /// Waits for any queued table preference writes to finish and resets the tail.
  @visibleForTesting
  Future<void> drainTablePrefsQueue() async {
    final tail = _tablePrefsTail;
    if (tail != null) {
      await tail.catchError((_) {});
    }
    _tablePrefsTail = null;
  }

  /// Replaces the tables stored in SharedPreferences.
  Future<void> saveLocalTables(List<TableModel> tables) {
    return _enqueueTablePrefsWrite(() => _saveLocalTablesUnsafe(tables));
  }

  Future<void> _saveLocalTablesUnsafe(List<TableModel> tables) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        prefSyncedTablesKey,
        jsonEncode(tables.map((t) => t.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('SyncSettings: saveLocalTables warning: $e');
    }
  }

  Future<void> upsertLocalTable(TableModel table) {
    return _enqueueTablePrefsWrite(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (!prefs.containsKey(prefSyncedTablesKey)) return;
        final existing = await getLocalTables();
        final idx = existing.indexWhere((t) => t.id == table.id);
        if (idx == -1) {
          existing.add(table);
        } else {
          existing[idx] = table;
        }
        await _saveLocalTablesUnsafe(existing);
      } catch (_) {}
    });
  }

  Future<void> removeLocalTable(int tableId) {
    return _enqueueTablePrefsWrite(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (!prefs.containsKey(prefSyncedTablesKey)) return;
        final existing = await getLocalTables();
        existing.removeWhere((t) => t.id == tableId);
        await _saveLocalTablesUnsafe(existing);
      } catch (_) {}
    });
  }

  Future<void> removeLocalTablesForFloor(int floorId) {
    return _enqueueTablePrefsWrite(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (!prefs.containsKey(prefSyncedTablesKey)) return;
        final existing = await getLocalTables();
        existing.removeWhere((t) => t.floorId == floorId);
        await _saveLocalTablesUnsafe(existing);
      } catch (_) {}
    });
  }

  Future<void> updateLocalTableStatus({
    required int tableId,
    required String status,
    required bool hasActiveOrder,
    int? activeOrderId,
    String? activeOrderNumber,
  }) {
    return _enqueueTablePrefsWrite(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (!prefs.containsKey(prefSyncedTablesKey)) return;
        final existing = await getLocalTables();
        final idx = existing.indexWhere((t) => t.id == tableId);
        if (idx == -1) return;
        final t = existing[idx];
        existing[idx] = t.copyWith(
          status: status,
          hasActiveOrder: hasActiveOrder,
          activeOrderId: hasActiveOrder ? activeOrderId : null,
          activeOrderNumber: hasActiveOrder ? activeOrderNumber : null,
        );
        await _saveLocalTablesUnsafe(existing);
      } catch (_) {}
    });
  }

  /// Returns tables stored in SharedPreferences, optionally filtered by [floorId].
  Future<List<TableModel>> getLocalTables({int? floorId}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefSyncedTablesKey);
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw) as List<dynamic>;
      final tables = list
          .map((item) => TableModel.fromJson(Map<String, dynamic>.from(item as Map)))
          .toList();
      if (floorId != null) {
        return tables.where((t) => t.floorId == floorId).toList();
      }
      return tables;
    } catch (e) {
      debugPrint('SyncSettings: getLocalTables failed: $e');
      return [];
    }
  }

  /// Returns true when Sync Settings has previously stored data in SharedPreferences.
  Future<bool> hasSyncedSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.containsKey(prefSyncedSettingsAt);
    } catch (_) {
      return false;
    }
  }

  /// Persists or clears the active Cash Register shift ID in SharedPreferences & SQLite.
  Future<void> setLocalShiftId(int? shiftId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (shiftId != null && shiftId > 0) {
        await prefs.setInt(prefSyncedShiftIdKey, shiftId);
        await _setSqliteValue('synced_cash_shift_id', shiftId.toString());
      } else {
        await prefs.remove(prefSyncedShiftIdKey);
        await _setSqliteValue('synced_cash_shift_id', '');
      }
    } catch (e) {
      debugPrint('SettingsService setLocalShiftId error: $e');
    }
  }

  /// Returns the cash register shift ID that last triggered [syncSettings] or [setLocalShiftId].
  Future<int?> getLastSyncedShiftId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = prefs.getInt(prefSyncedShiftIdKey);
      if (id != null && id > 0) return id;
    } catch (_) {}

    final sqliteVal = await _getSqliteValue('synced_cash_shift_id');
    if (sqliteVal != null && sqliteVal.isNotEmpty) {
      final parsed = int.tryParse(sqliteVal);
      if (parsed != null && parsed > 0) return parsed;
    }
    return null;
  }

  /// When the settings were last successfully synced, or null if never.
  Future<DateTime?> getLastSyncedSettingsAt() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefSyncedSettingsAt);
      if (raw != null) {
        final dt = DateTime.tryParse(raw);
        if (dt != null) return dt;
      }
    } catch (_) {}

    final sqliteVal = await _getSqliteValue('synced_settings_at');
    if (sqliteVal != null) {
      final dt = DateTime.tryParse(sqliteVal);
      if (dt != null) return dt;
    }
    return null;
  }

  Future<bool> _readLocalBool(
    String sqliteKey,
    String prefKey, {
    bool defaultValue = false,
  }) async {
    final sqliteVal = await _getSqliteValue(sqliteKey);
    if (sqliteVal != null && sqliteVal.trim().isNotEmpty) {
      final norm = sqliteVal.trim().toLowerCase();
      if (norm == 'true' || norm == '1') return true;
      if (norm == 'false' || norm == '0') return false;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final val = prefs.getBool(prefKey);
      if (val != null) return val;
    } catch (_) {}
    return defaultValue;
  }

  Future<void> _writeLocalBool(
    SharedPreferences? prefs,
    String sqliteKey,
    String prefKey,
    bool value,
  ) async {
    await _setSqliteValue(sqliteKey, value ? 'true' : 'false');
    if (prefs != null) {
      await prefs.setBool(prefKey, value);
    }
  }

  /// Reads the local Print Receipt display toggles (SQLite first, then SharedPreferences).
  Future<OrderReceiptDisplaySettings> getOrderReceiptDisplaySettings() async {
    final showUserName = await _readLocalBool(
      'receipt_show_user_name',
      prefReceiptShowUserNameKey,
    );
    final rawShowRole = await _readLocalBool(
      'receipt_show_user_role',
      prefReceiptShowUserRoleKey,
    );
    final showCustomerName = await _readLocalBool(
      'receipt_show_customer_name',
      prefReceiptShowCustomerNameKey,
    );
    final showProductWithModifier = await _readLocalBool(
      'receipt_show_product_with_modifier',
      prefReceiptShowProductWithModifierKey,
    );
    final showProductTaxInSummary = await _readLocalBool(
      'receipt_show_product_tax_in_summary',
      prefReceiptShowProductTaxInSummaryKey,
    );
    final productWiseTaxPrint = await _readLocalBool(
      'receipt_product_wise_tax_print',
      prefReceiptProductWiseTaxPrintKey,
    );
    return OrderReceiptDisplaySettings(
      showUserName: showUserName,
      showUserRole: showUserName && rawShowRole,
      showCustomerName: showCustomerName,
      showProductWithModifier: showProductWithModifier,
      showProductTaxInSummary: showProductTaxInSummary,
      productWiseTaxPrint: productWiseTaxPrint,
    );
  }

  /// Persists the local Print Receipt display toggles to SQLite and SharedPreferences only.
  Future<bool> setOrderReceiptDisplaySettings({
    required bool showUserName,
    required bool showUserRole,
    required bool showCustomerName,
    bool? showProductWithModifier,
    bool? showProductTaxInSummary,
    bool? productWiseTaxPrint,
  }) async {
    final effectiveRole = showUserName && showUserRole;
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}

    await _writeLocalBool(
      prefs,
      'receipt_show_user_name',
      prefReceiptShowUserNameKey,
      showUserName,
    );
    await _writeLocalBool(
      prefs,
      'receipt_show_user_role',
      prefReceiptShowUserRoleKey,
      effectiveRole,
    );
    await _writeLocalBool(
      prefs,
      'receipt_show_customer_name',
      prefReceiptShowCustomerNameKey,
      showCustomerName,
    );
    if (showProductWithModifier != null) {
      await _writeLocalBool(
        prefs,
        'receipt_show_product_with_modifier',
        prefReceiptShowProductWithModifierKey,
        showProductWithModifier,
      );
    }
    if (showProductTaxInSummary != null) {
      await _writeLocalBool(
        prefs,
        'receipt_show_product_tax_in_summary',
        prefReceiptShowProductTaxInSummaryKey,
        showProductTaxInSummary,
      );
    }
    if (productWiseTaxPrint != null) {
      await _writeLocalBool(
        prefs,
        'receipt_product_wise_tax_print',
        prefReceiptProductWiseTaxPrintKey,
        productWiseTaxPrint,
      );
    }
    syncRevision.value++;
    return true;
  }

  /// Reads the local Label Printing toggles (SQLite first, then SharedPreferences).
  /// `showModifiers` defaults to `true`; `showModifierPrice` defaults to `false`.
  /// Both options are stored and evaluated independently.
  Future<LabelPrintingSettings> getLabelPrintingSettings() async {
    final showModifiers = await _readLocalBool(
      'label_show_modifiers',
      prefLabelShowModifiersKey,
      defaultValue: true,
    );
    final showModifierPrice = await _readLocalBool(
      'label_show_modifier_price',
      prefLabelShowModifierPriceKey,
      defaultValue: false,
    );
    return LabelPrintingSettings(
      showModifiers: showModifiers,
      showModifierPrice: showModifierPrice,
    );
  }

  /// Persists Label Printing toggles locally without modifying Order Receipt settings.
  Future<bool> setLabelPrintingSettings({
    required bool showModifiers,
    required bool showModifierPrice,
  }) async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}

    await _writeLocalBool(
      prefs,
      'label_show_modifiers',
      prefLabelShowModifiersKey,
      showModifiers,
    );
    await _writeLocalBool(
      prefs,
      'label_show_modifier_price',
      prefLabelShowModifierPriceKey,
      showModifierPrice,
    );
    syncRevision.value++;
    return true;
  }

  /// Reads the local Barcode Label Printing toggles (SQLite first, then SharedPreferences).
  Future<BarcodeLabelPrintingSettings> getBarcodeLabelPrintingSettings() async {
    final showProductPrice = await _readLocalBool(
      'barcode_label_show_price',
      prefBarcodeLabelShowPriceKey,
      defaultValue: false,
    );
    return BarcodeLabelPrintingSettings(
      showProductPrice: showProductPrice,
    );
  }

  /// Persists Barcode Label Printing toggles locally without modifying receipt or label settings.
  Future<bool> setBarcodeLabelPrintingSettings({
    required bool showProductPrice,
  }) async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {}

    await _writeLocalBool(
      prefs,
      'barcode_label_show_price',
      prefBarcodeLabelShowPriceKey,
      showProductPrice,
    );
    syncRevision.value++;
    return true;
  }
}


