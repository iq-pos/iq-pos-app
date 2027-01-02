import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/floor_table_model.dart';
import '../models/business_module_config.dart';
import '../models/tax_model.dart';
import '../services/business_module_service.dart';
import '../services/floor_table_service.dart';
import '../services/image_sync_service.dart';
import '../services/offline_sync_service.dart';
import '../services/printer_service.dart';
import '../services/receipt_service.dart';
import '../services/settings_service.dart';
import '../services/table_qr_pdf_service.dart';
import '../services/report_email_service.dart';
import '../widgets/smart_order_qr_dialog.dart';
import '../state/floor_plan_state.dart';
import '../utils/api_error_helper.dart';
import '../utils/order_pricing.dart';
import '../widgets/api_error_dialog.dart';
import 'app_restart_loading_screen.dart';
import 'floor_plan_editor_screen.dart';

// ══════════════════════════════════════════════════════
//  SETTINGS & POS CONFIGURATION
//  Every card owns its own state: it loads only its own
//  data, saves only its own data, and reports its own
//  result — nothing here triggers a page-wide reload.
// ══════════════════════════════════════════════════════

/// Inline success/error message shown in a card's footer.
class _CardFeedback {
  final String message;
  final bool isError;
  const _CardFeedback(this.message, {this.isError = false});
}

/// The 8 settings categories selectable from the right-side navigation section.
enum SettingsCategory {
  syncSettings,
  gridLayout,
  printReceiptSettings,
  floorTableManagement,
  smartOrdering,
  emailSettings,
  offlineModeSettings,
  pendingEmergencyTrain,
}

class _SettingsNavOption {
  final SettingsCategory category;
  final int index;
  final String title;
  final String subtitle;
  final IconData icon;

  const _SettingsNavOption({
    required this.category,
    required this.index,
    required this.title,
    required this.subtitle,
    required this.icon,
  });
}

const List<_SettingsNavOption> _kSettingsCategories = [
  _SettingsNavOption(
    category: SettingsCategory.syncSettings,
    index: 1,
    title: 'Sync Settings',
    subtitle: 'Cloud sync, tax rate & round-off calculation',
    icon: Icons.sync_rounded,
  ),
  _SettingsNavOption(
    category: SettingsCategory.gridLayout,
    index: 2,
    title: 'Product, ODS & KDS Grid Layout Settings',
    subtitle: 'Grid columns, product images & KDS orientation',
    icon: Icons.grid_view_rounded,
  ),
  _SettingsNavOption(
    category: SettingsCategory.printReceiptSettings,
    index: 3,
    title: 'Print Receipt Settings',
    subtitle: 'Receipt fields, label & barcode label settings',
    icon: Icons.receipt_long_rounded,
  ),
  _SettingsNavOption(
    category: SettingsCategory.floorTableManagement,
    index: 4,
    title: 'Floor & Table Management',
    subtitle: 'Dining floors, table layout & floor plan mode',
    icon: Icons.table_restaurant_rounded,
  ),
  _SettingsNavOption(
    category: SettingsCategory.smartOrdering,
    index: 5,
    title: 'Smart Ordering & Customer Settings',
    subtitle: 'Table QR ordering, URL & customer auth',
    icon: Icons.phone_android_rounded,
  ),
  _SettingsNavOption(
    category: SettingsCategory.emailSettings,
    index: 6,
    title: 'Email Configuration',
    subtitle: 'Report recipient email & automated notifications',
    icon: Icons.mark_email_read_outlined,
  ),
  _SettingsNavOption(
    category: SettingsCategory.offlineModeSettings,
    index: 7,
    title: 'Offline Mode Settings',
    subtitle: 'Automatic switch back to Online Mode',
    icon: Icons.cloud_sync_rounded,
  ),
  _SettingsNavOption(
    category: SettingsCategory.pendingEmergencyTrain,
    index: 8,
    title: 'Pending Emergency Train',
    subtitle: 'Scrolling bar for pending & active delivery orders',
    icon: Icons.train_rounded,
  ),
];

class SettingsScreen extends StatefulWidget {
  final SettingsCategory initialCategory;

  const SettingsScreen({
    super.key,
    this.initialCategory = SettingsCategory.syncSettings,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late SettingsCategory _activeCategory;

  List<_SettingsNavOption> get _visibleCategories {
    final isDineIn = BusinessModuleService.instance.isDineInEnabled();
    final isEmail = BusinessModuleService.instance.isEmailConfigEnabled();
    final isSmartOrdering = BusinessModuleService.instance.isSmartOrderingEnabled();
    final isOnlineMode = BusinessModuleService.instance.isOnlineModeEnabled();

    return _kSettingsCategories.where((opt) {
      if (opt.category == SettingsCategory.floorTableManagement && !isDineIn) {
        return false;
      }
      if (opt.category == SettingsCategory.emailSettings && !isEmail) {
        return false;
      }
      if (opt.category == SettingsCategory.smartOrdering && !isSmartOrdering) {
        return false;
      }
      if (opt.category == SettingsCategory.offlineModeSettings && !isOnlineMode) {
        return false;
      }
      return true;
    }).map((opt) {
      if (opt.category == SettingsCategory.gridLayout && !isDineIn) {
        return const _SettingsNavOption(
          category: SettingsCategory.gridLayout,
          index: 2,
          title: 'Product Grid Layout Settings',
          subtitle: 'Grid columns & product images',
          icon: Icons.grid_view_rounded,
        );
      }
      return opt;
    }).toList();
  }

  SettingsCategory get _effectiveActiveCategory {
    final visible = _visibleCategories;
    if (!visible.any((opt) => opt.category == _activeCategory)) {
      return visible.isNotEmpty ? visible.first.category : SettingsCategory.syncSettings;
    }
    return _activeCategory;
  }

  // ── Card 0: Sync Settings ────────────────────────────────
  bool _isSyncingSettings = false;
  DateTime? _lastSyncedSettingsAt;
  double? _syncedTax;
  int? _syncedTaxCount;
  int? _syncedTaxGroupCount;
  TaxGroupModel? _syncedActiveTaxGroup;
  bool _syncedProductBasedTaxAllowed = false;
  bool _syncedProductBasedTaxEnabled = false;
  String _syncedTaxMode = 'overall_tax_only';
  int? _syncedFloorCount;
  int? _syncedTableCount;
  int? _syncedPaymentMethodCount;
  int? _syncedLanPrinterCount;
  _CardFeedback? _syncSettingsFeedback;

  // ── Card 1: Product, ODS & KDS grid layout ─────────────────
  bool _isLoadingGrid = true;
  bool _isSavingGrid = false;
  int _savedGridColumns = 4;
  int _draftGridColumns = 4;
  bool _savedShowProductImages = true;
  bool _draftShowProductImages = true;
  int _savedOdsGridColumns = 4;
  int _draftOdsGridColumns = 4;
  int _savedKdsGridColumns = 1;
  int _draftKdsGridColumns = 1;
  String _savedKdsOrientation = 'Vertical';
  String _draftKdsOrientation = 'Vertical';
  int _savedKdsSyncWindowMinutes = 15;
  int _draftKdsSyncWindowMinutes = 15;
  bool _savedDirectCloseTicket = true;
  bool _draftDirectCloseTicket = true;
  _CardFeedback? _gridFeedback;

  // ── Card 2: Floor & table management ────────────────────
  bool _isLoadingFloors = true;
  List<FloorModel> _floors = [];
  FloorModel? _selectedFloor;
  bool _isLoadingTables = false;
  List<TableModel> _tables = [];
  int _qrOrderType = SettingsService.kQrOrderTypeDynamic;
  _CardFeedback? _floorFeedback;

  // ── Floor Plan Management & Preview State ────────────────
  bool _isUpdatingFloorPlan = false;
  FloorModel? _selectedFpFloor;
  DateTime? _floorPlanLastUpdatedAt;
  _CardFeedback? _fpFeedback;

  // ── Card 3: Tax percentage ──────────────────────────────
  bool _isLoadingTax = true;
  bool _isSavingTax = false;
  double _savedTaxPercentage = 0.0;
  bool _taxAllowed = false;
  bool _savedProductBasedTaxEnabled = false;
  bool _draftProductBasedTaxEnabled = false;
  final TextEditingController _taxCtrl = TextEditingController();
  _CardFeedback? _taxFeedback;

  // ── Card 4: Smart Ordering & Customer Settings ──────────
  bool _isLoadingSmartOrdering = true;
  bool _isSavingSmartOrdering = false;
  bool _savedRegisterWithPassword = false;
  bool _draftRegisterWithPassword = false;
  String _savedSmartOrderingUrl = 'https://smart-ordering.iqpos.in';
  bool _savedShowPrintQrInCart = true;
  bool _draftShowPrintQrInCart = true;
  final TextEditingController _smartOrderingUrlCtrl = TextEditingController();
  _CardFeedback? _smartOrderingFeedback;

  // ── Card 5: Email Configuration ──────
  bool _isSavingEmailSettings = false;
  String _savedReportRecipientEmail = '';
  bool _savedEnableSendEmail = false;
  bool _draftEnableSendEmail = false;
  final TextEditingController _reportEmailCtrl = TextEditingController();
  _CardFeedback? _emailFeedback;

  // ── Card 6: Round-Off Configuration ──────────────────────
  bool _isLoadingRoundOff = true;
  bool _isSavingRoundOff = false;
  bool _savedRoundOffEnabled = true;
  bool _draftRoundOffEnabled = true;
  String _savedRoundOffType = SettingsService.kRoundOffTypeUp;
  String _draftRoundOffType = SettingsService.kRoundOffTypeUp;
  double _savedRoundOffValue = 0.05;
  double _draftRoundOffValue = 0.05;
  _CardFeedback? _roundOffFeedback;
  final TextEditingController _testCalcAmountCtrl =
      TextEditingController(text: '10.23');
  double _testCalcAmount = 10.23;
  String? _syncedRoundOffLabel;

  bool get _isRoundOffDirty =>
      _draftRoundOffEnabled != _savedRoundOffEnabled ||
      _draftRoundOffType != _savedRoundOffType ||
      (_draftRoundOffValue - _savedRoundOffValue).abs() > 0.0001;

  // ── Card 7: Customer Points Configuration ────────────────
  bool _isLoadingPoints = true;
  bool _isSavingPoints = false;
  int _savedPointsValue = SettingsService.defaultPointsValue;
  double _savedPointsMinOrder = SettingsService.defaultPointsMinOrderAmount;
  double _savedPointsRedeemAmount = SettingsService.defaultPointsRedeemAmount;
  final TextEditingController _pointsValueCtrl = TextEditingController(text: '100');
  final TextEditingController _pointsMinOrderCtrl = TextEditingController(text: '10.00');
  final TextEditingController _pointsRedeemAmountCtrl = TextEditingController(text: '1.00');
  _CardFeedback? _pointsFeedback;
  String? _syncedPointsLabel;

  // ── Offline Mode Settings ────────────────────────────────
  bool _isLoadingOfflineMode = true;
  bool _isSavingOfflineMode = false;
  bool _savedAutoSwitchOnline = false;
  bool _draftAutoSwitchOnline = false;
  int _savedAutoSwitchIntervalSeconds =
      SettingsService.defaultAutoSwitchOnlineIntervalSeconds;
  int _draftAutoSwitchIntervalSeconds =
      SettingsService.defaultAutoSwitchOnlineIntervalSeconds;
  bool _savedAutoSwitchIsCustom = false;
  bool _draftAutoSwitchIsCustom = false;
  final TextEditingController _autoSwitchIntervalCtrl = TextEditingController(
    text: '1',
  );
  _CardFeedback? _offlineModeFeedback;

  String _formatAutoSwitchInterval(int seconds) {
    if (seconds < 60) return '$seconds seconds';
    if (seconds % 60 == 0) {
      final mins = seconds ~/ 60;
      return mins == 1 ? '1 minute' : '$mins minutes';
    }
    return '${seconds}s';
  }

  String _presetLabelForSeconds(int seconds) {
    switch (seconds) {
      case 30:
        return '30 Seconds';
      case 60:
        return '1 Minute';
      case 120:
        return '2 Minutes';
      case 300:
        return '5 Minutes';
      default:
        return _formatAutoSwitchInterval(seconds);
    }
  }

  bool get _isOfflineModeDirty {
    if (_draftAutoSwitchOnline != _savedAutoSwitchOnline) return true;
    if (!_draftAutoSwitchOnline) return false;
    if (_draftAutoSwitchIsCustom != _savedAutoSwitchIsCustom) return true;
    if (_draftAutoSwitchIsCustom) {
      final mins = int.tryParse(_autoSwitchIntervalCtrl.text.trim());
      if (mins == null) return true;
      return (mins * 60) != _savedAutoSwitchIntervalSeconds;
    }
    return _draftAutoSwitchIntervalSeconds != _savedAutoSwitchIntervalSeconds;
  }

  // ── Pending Emergency Train Settings ─────────────────────
  bool _isLoadingPendingTrain = true;
  bool _isSavingPendingTrain = false;
  bool _savedPendingTrainEnabled = false;
  bool _draftPendingTrainEnabled = false;
  int _savedPendingTrainIntervalSeconds =
      SettingsService.defaultPendingEmergencyTrainIntervalSeconds;
  int _draftPendingTrainIntervalSeconds =
      SettingsService.defaultPendingEmergencyTrainIntervalSeconds;
  bool _savedPendingTrainIsCustom = false;
  bool _draftPendingTrainIsCustom = false;
  int _savedPendingTrainSpeed =
      SettingsService.defaultPendingEmergencyTrainSpeed;
  int _draftPendingTrainSpeed =
      SettingsService.defaultPendingEmergencyTrainSpeed;
  final TextEditingController _pendingTrainIntervalCtrl = TextEditingController(
    text: '1',
  );
  _CardFeedback? _pendingTrainFeedback;

  String _pendingTrainSpeedLabel(int speed) {
    if (speed <= 15) return 'Extremely Slow';
    if (speed <= 35) return 'Slow';
    if (speed <= 65) return 'Normal';
    if (speed <= 85) return 'Fast';
    return 'Very Fast';
  }

  String _pendingTrainPresetLabel(int seconds) {
    switch (seconds) {
      case 15:
        return '15 Sec';
      case 30:
        return '30 Sec';
      case 60:
        return '1 Min';
      default:
        return _formatAutoSwitchInterval(seconds);
    }
  }

  bool get _isPendingTrainDirty {
    if (_draftPendingTrainEnabled != _savedPendingTrainEnabled) return true;
    if (!_draftPendingTrainEnabled) return false;
    if (_draftPendingTrainSpeed != _savedPendingTrainSpeed) return true;
    if (_draftPendingTrainIsCustom != _savedPendingTrainIsCustom) return true;
    if (_draftPendingTrainIsCustom) {
      final mins = int.tryParse(_pendingTrainIntervalCtrl.text.trim());
      if (mins == null) return true;
      return (mins * 60) != _savedPendingTrainIntervalSeconds;
    }
    return _draftPendingTrainIntervalSeconds !=
        _savedPendingTrainIntervalSeconds;
  }

  bool get _isPointsDirty {
    final pv = int.tryParse(_pointsValueCtrl.text.trim());
    final minO = double.tryParse(_pointsMinOrderCtrl.text.trim());
    final redA = double.tryParse(_pointsRedeemAmountCtrl.text.trim());
    if (pv == null || minO == null || redA == null) return true;
    return pv != _savedPointsValue ||
        (minO - _savedPointsMinOrder).abs() > 0.001 ||
        (redA - _savedPointsRedeemAmount).abs() > 0.001;
  }

  // View Orders Settings
  bool _isLoadingViewOrders = false;
  bool _isSavingViewOrders = false;
  String _savedViewOrdersMode = SettingsService.kViewOrdersModeIndividual;
  String _draftViewOrdersMode = SettingsService.kViewOrdersModeIndividual;
  _CardFeedback? _viewOrdersFeedback;

  bool get _isViewOrdersDirty => _draftViewOrdersMode != _savedViewOrdersMode;

  // Print Receipt Settings (local terminal receipt display options)
  bool _isLoadingPrintReceipt = true;
  bool _isSavingPrintReceipt = false;
  bool _savedReceiptShowUserName = false;
  bool _savedReceiptShowUserRole = false;
  bool _savedReceiptShowCustomerName = false;
  bool _savedReceiptShowProductWithModifier = false;
  bool _savedReceiptShowProductTaxInSummary = false;
  bool _savedReceiptProductWiseTaxPrint = false;
  bool _draftReceiptShowUserName = false;
  bool _draftReceiptShowUserRole = false;
  bool _draftReceiptShowCustomerName = false;
  bool _draftReceiptShowProductWithModifier = false;
  bool _draftReceiptShowProductTaxInSummary = false;
  bool _draftReceiptProductWiseTaxPrint = false;
  _CardFeedback? _printReceiptFeedback;

  bool get _isPrintReceiptDirty =>
      _draftReceiptShowUserName != _savedReceiptShowUserName ||
      (_draftReceiptShowUserName && _draftReceiptShowUserRole) !=
          (_savedReceiptShowUserName && _savedReceiptShowUserRole) ||
      _draftReceiptShowCustomerName != _savedReceiptShowCustomerName ||
      _draftReceiptShowProductWithModifier !=
          _savedReceiptShowProductWithModifier ||
      _draftReceiptShowProductTaxInSummary !=
          _savedReceiptShowProductTaxInSummary ||
      _draftReceiptProductWiseTaxPrint != _savedReceiptProductWiseTaxPrint;

  // Label Printing Settings (local terminal 30x50 mm label options)
  bool _isLoadingLabelPrinting = true;
  bool _isSavingLabelPrinting = false;
  bool _savedLabelShowModifiers = true;
  bool _savedLabelShowModifierPrice = false;
  bool _draftLabelShowModifiers = true;
  bool _draftLabelShowModifierPrice = false;
  _CardFeedback? _labelPrintingFeedback;

  bool get _isLabelPrintingDirty =>
      _draftLabelShowModifiers != _savedLabelShowModifiers ||
      _draftLabelShowModifierPrice != _savedLabelShowModifierPrice;

  // Barcode Label Printing Settings (local terminal barcode label options)
  bool _isLoadingBarcodeLabelPrinting = true;
  bool _isSavingBarcodeLabelPrinting = false;
  bool _savedBarcodeLabelShowPrice = false;
  bool _draftBarcodeLabelShowPrice = false;
  _CardFeedback? _barcodeLabelPrintingFeedback;

  bool get _isBarcodeLabelPrintingDirty =>
      _draftBarcodeLabelShowPrice != _savedBarcodeLabelShowPrice;

  @override
  void initState() {
    super.initState();
    _activeCategory = widget.initialCategory;
    SettingsService.instance.syncRevision.addListener(_onExternalSettingsSync);
    // Independent section loads — changing one card never refetches the others.
    _loadSyncSettingsStatus();
    _loadGridSettings();
    _loadPrintReceiptSettings();
    _loadLabelPrintingSettings();
    _loadBarcodeLabelPrintingSettings();
    _loadViewOrdersSettings();
    _loadFloors();
    _loadTaxSettings();
    _loadSmartOrderingSettings();
    _loadEmailSettings();
    _loadRoundOffSettings();
    _loadPointsSettings();
    _loadQrOrderType();
    _loadOfflineModeSettings();
    _loadPendingTrainSettings();
  }

  void _onExternalSettingsSync() {
    _loadSyncSettingsStatus();
    _loadPrintReceiptSettings();
    _loadLabelPrintingSettings();
    _loadBarcodeLabelPrintingSettings();
    _loadRoundOffSettings();
    _loadPointsSettings();
    _loadViewOrdersSettings();
    _loadQrOrderType();
    _loadPendingTrainSettings();
  }

  Future<void> _loadQrOrderType() async {
    final ot = await SettingsService.instance.getQrOrderType();
    if (!mounted) return;
    if (_qrOrderType != ot) {
      setState(() => _qrOrderType = ot);
    }
  }

  @override
  void dispose() {
    SettingsService.instance.syncRevision.removeListener(_onExternalSettingsSync);
    _taxCtrl.dispose();
    _smartOrderingUrlCtrl.dispose();
    _reportEmailCtrl.dispose();
    _testCalcAmountCtrl.dispose();
    _pointsValueCtrl.dispose();
    _pointsMinOrderCtrl.dispose();
    _pointsRedeemAmountCtrl.dispose();
    _autoSwitchIntervalCtrl.dispose();
    _pendingTrainIntervalCtrl.dispose();
    super.dispose();
  }

  // ══════════════════════════════════════════════════
  //  CARD 0 — SYNC SETTINGS
  // ══════════════════════════════════════════════════

  /// Reads the last-sync metadata from SharedPreferences so the card can
  /// show "Last synced: ..." without making a network request.
  Future<void> _loadSyncSettingsStatus() async {
    final svc = SettingsService.instance;
    final lastAt = await svc.getLastSyncedSettingsAt();
    final tax = await svc.getLocalTax();
    final taxes = await svc.getLocalTaxes(forceReload: true);
    final taxGroups = await svc.getLocalTaxGroups(forceReload: true);
    final activeTaxGroup = await svc.getLocalActiveTaxGroup(forceReload: true);
    final hasFloors = await svc.hasSyncedFloors();
    final floors = await svc.getLocalFloors();
    final hasTables = await svc.hasSyncedTables();
    final tables = hasTables ? await svc.getLocalTables() : const <TableModel>[];
    final hasPayments = await svc.hasSyncedPaymentMethods();
    final paymentMethods = hasPayments
        ? await svc.getLocalPaymentMethods()
        : const <Map<String, dynamic>>[];
    final lanCount = await svc.getSyncedLanPrinterCount();
    final roundOff = await svc.getRoundOffSettings();
    final pointsCfg = await svc.getPointsSettings();
    final ptAllowed = await svc.getProductBasedTaxAllowed();
    final ptEnabled = await svc.getProductBasedTaxEnabled();
    final ptMode = await svc.getTaxMode();
    if (!mounted) return;
    setState(() {
      _lastSyncedSettingsAt = lastAt;
      _syncedTax = lastAt != null ? tax : null;
      _syncedTaxCount = lastAt != null ? taxes.length : null;
      _syncedTaxGroupCount = lastAt != null ? taxGroups.length : null;
      _syncedActiveTaxGroup = lastAt != null ? activeTaxGroup : null;
      _syncedProductBasedTaxAllowed = ptAllowed;
      _syncedProductBasedTaxEnabled = ptEnabled;
      _syncedTaxMode = ptMode;
      _syncedFloorCount = lastAt != null && (hasFloors || floors.isNotEmpty)
          ? floors.length
          : null;
      _syncedTableCount = (lastAt != null && hasTables) ? tables.length : null;
      _syncedPaymentMethodCount =
          (lastAt != null && hasPayments) ? paymentMethods.length : null;
      _syncedLanPrinterCount =
          (lastAt != null && lanCount != null) ? lanCount : null;
      _syncedRoundOffLabel = lastAt != null
          ? (roundOff.enabled
              ? '${roundOff.type} ${roundOff.value.toStringAsFixed(2)}'
              : 'Disabled')
          : null;
      final rateLabel = pointsCfg.redeemAmount % 1 == 0
          ? pointsCfg.redeemAmount.toStringAsFixed(0)
          : pointsCfg.redeemAmount.toStringAsFixed(2);
      _syncedPointsLabel = lastAt != null
          ? '${pointsCfg.pointsValue} pts · 100=₹$rateLabel'
          : null;
    });
  }

  Future<void> _syncSettingsNow() async {
    setState(() {
      _isSyncingSettings = true;
      _syncSettingsFeedback = null;
    });

    late final Map<String, dynamic> res;
    try {
      res = await SettingsService.instance.syncSettings();
    } catch (e) {
      res = ApiErrorHelper.fromException(e);
    }
    if (!mounted) return;

    if (res['success'] == true) {
      setState(() {
        _isSyncingSettings = false;
        _lastSyncedSettingsAt = DateTime.now();
        _syncedTax = res['tax'] as double?;
        _syncedFloorCount = res['floorCount'] as int?;
        _syncedTaxCount = res['taxCount'] as int?;
        _syncedTaxGroupCount = res['taxGroupCount'] as int?;
        _syncedActiveTaxGroup = res['activeTaxGroup'] as TaxGroupModel?;
        _syncedProductBasedTaxAllowed = res['productBasedTaxAllowed'] == true;
        _syncedProductBasedTaxEnabled = res['productBasedTaxEnabled'] == true;
        _syncedTaxMode = res['taxMode']?.toString() ?? _syncedTaxMode;
        _syncedTableCount = res['tableCount'] as int?;
        _syncedPaymentMethodCount = res['paymentMethodCount'] as int?;
        _syncedLanPrinterCount = res['lanPrinterCount'] as int?;
        _syncSettingsFeedback = const _CardFeedback(
          'Settings synced and saved to local storage.',
        );
        // Refresh displayed values to match synced data.
        _loadSyncSettingsStatus();
        _loadTaxSettings();
        _loadFloors();
        _loadRoundOffSettings();
        _loadPointsSettings();
        _loadQrOrderType();
      });
    } else {
      setState(() {
        _isSyncingSettings = false;
        _syncSettingsFeedback = null;
      });
      await showApiErrorPopupFromResult(context, res);
    }
  }

  // ══════════════════════════════════════════════════
  //  CARD 1 — PRODUCT & ODS GRID LAYOUT
  // ══════════════════════════════════════════════════

  Future<void> _loadGridSettings() async {
    setState(() => _isLoadingGrid = true);
    final cols = await SettingsService.instance.getProductGridColumns();
    final showImages = await SettingsService.instance.getShowProductImages();
    final odsCols = await SettingsService.instance.getOdsCardGridColumns();
    final kdsCols = await SettingsService.instance.getKdsCardGridColumns();
    final kdsOri = await SettingsService.instance.getKdsOrientation();
    final kdsWin = await SettingsService.instance.getKdsSyncWindowMinutes();
    final directClose = await SettingsService.instance.getDirectCloseTicket();
    if (!mounted) return;
    setState(() {
      _savedGridColumns = cols;
      _draftGridColumns = cols;
      _savedShowProductImages = showImages;
      _draftShowProductImages = showImages;
      _savedOdsGridColumns = odsCols;
      _draftOdsGridColumns = odsCols;
      _savedKdsGridColumns = kdsCols;
      _draftKdsGridColumns = kdsCols;
      _savedKdsOrientation = kdsOri;
      _draftKdsOrientation = kdsOri;
      _savedKdsSyncWindowMinutes = kdsWin;
      _draftKdsSyncWindowMinutes = kdsWin;
      _savedDirectCloseTicket = directClose;
      _draftDirectCloseTicket = directClose;
      _isLoadingGrid = false;
    });
  }

  bool get _isGridDirty {
    final isDineIn = BusinessModuleService.instance.isDineInEnabled();
    final productDirty = _draftGridColumns != _savedGridColumns ||
        _draftShowProductImages != _savedShowProductImages ||
        _draftKdsSyncWindowMinutes != _savedKdsSyncWindowMinutes ||
        _draftDirectCloseTicket != _savedDirectCloseTicket;
    if (!isDineIn) return productDirty;
    return productDirty ||
        _draftOdsGridColumns != _savedOdsGridColumns ||
        _draftKdsGridColumns != _savedKdsGridColumns ||
        _draftKdsOrientation != _savedKdsOrientation;
  }

  Future<void> _saveGridSettings() async {
    setState(() {
      _isSavingGrid = true;
      _gridFeedback = null;
    });

    final okCols = await SettingsService.instance.setProductGridColumns(_draftGridColumns);
    final okImages = await SettingsService.instance.setShowProductImages(_draftShowProductImages);
    final okOdsCols = await SettingsService.instance.setOdsCardGridColumns(_draftOdsGridColumns);
    final okKdsCols = await SettingsService.instance.setKdsCardGridColumns(_draftKdsGridColumns);
    final okKdsOri = await SettingsService.instance.setKdsOrientation(_draftKdsOrientation);
    final okKdsWin = await SettingsService.instance.setKdsSyncWindowMinutes(_draftKdsSyncWindowMinutes);
    final okDirectClose = await SettingsService.instance.setDirectCloseTicket(_draftDirectCloseTicket);
    if (!mounted) return;

    setState(() {
      _isSavingGrid = false;
      if (okCols && okImages && okOdsCols && okKdsCols && okKdsOri && okKdsWin && okDirectClose) {
        _savedGridColumns = _draftGridColumns;
        _savedShowProductImages = _draftShowProductImages;
        _savedOdsGridColumns = _draftOdsGridColumns;
        _savedKdsGridColumns = _draftKdsGridColumns;
        _savedKdsOrientation = _draftKdsOrientation;
        _savedKdsSyncWindowMinutes = _draftKdsSyncWindowMinutes;
        _savedDirectCloseTicket = _draftDirectCloseTicket;
        final isDineIn = BusinessModuleService.instance.isDineInEnabled();
        _gridFeedback = _CardFeedback(
          isDineIn
              ? 'Grid & KDS settings saved — $_draftGridColumns products/row, images ${_draftShowProductImages ? "enabled" : "hidden"}, ODS $_draftOdsGridColumns/row, KDS $_draftKdsGridColumns/row ($_draftKdsOrientation), sync window ${_draftKdsSyncWindowMinutes == 0 ? "All" : "$_draftKdsSyncWindowMinutes min"}, direct close ${_draftDirectCloseTicket ? "ON" : "OFF"}.'
              : 'Grid & KDS settings saved — $_draftGridColumns products/row, images ${_draftShowProductImages ? "enabled" : "hidden"}, sync window ${_draftKdsSyncWindowMinutes == 0 ? "All" : "$_draftKdsSyncWindowMinutes min"}, direct close ${_draftDirectCloseTicket ? "ON" : "OFF"}.',
        );
      } else {
        _gridFeedback = const _CardFeedback(
          'Could not save grid settings. Please try again.',
          isError: true,
        );
      }
    });
  }

  // ══════════════════════════════════════════════════
  //  VIEW ORDERS SETTINGS (COMMON / INDIVIDUAL VIEW)
  // ══════════════════════════════════════════════════

  Future<void> _loadViewOrdersSettings() async {
    final mode = await SettingsService.instance.getViewOrdersMode();
    if (!mounted) return;
    if (_savedViewOrdersMode != mode || _draftViewOrdersMode != mode) {
      setState(() {
        _savedViewOrdersMode = mode;
        _draftViewOrdersMode = mode;
        _isLoadingViewOrders = false;
      });
    }
  }

  Future<void> _saveViewOrdersSettings() async {
    setState(() {
      _isSavingViewOrders = true;
      _viewOrdersFeedback = null;
    });
    try {
      final success = await SettingsService.instance.setViewOrdersMode(_draftViewOrdersMode);
      if (!mounted) return;
      setState(() {
        _isSavingViewOrders = false;
        if (success) {
          _savedViewOrdersMode = _draftViewOrdersMode;
          _viewOrdersFeedback = const _CardFeedback(
            'View Orders settings saved successfully.',
          );
        } else {
          _viewOrdersFeedback = const _CardFeedback(
            'Failed to save View Orders settings. Please try again.',
            isError: true,
          );
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isSavingViewOrders = false;
        _viewOrdersFeedback = null;
      });
      await showApiErrorPopupFromResult(context, ApiErrorHelper.fromException(e));
    }
  }

  // ══════════════════════════════════════════════════
  //  PRINT RECEIPT SETTINGS (ORDER RECEIPT FIELDS)
  // ══════════════════════════════════════════════════

  Future<void> _loadPrintReceiptSettings() async {
    final cfg =
        await SettingsService.instance.getOrderReceiptDisplaySettings();
    if (!mounted) return;
    setState(() {
      _savedReceiptShowUserName = cfg.showUserName;
      _savedReceiptShowUserRole = cfg.effectiveShowUserRole;
      _savedReceiptShowCustomerName = cfg.showCustomerName;
      _savedReceiptShowProductWithModifier = cfg.showProductWithModifier;
      _savedReceiptShowProductTaxInSummary = cfg.showProductTaxInSummary;
      _savedReceiptProductWiseTaxPrint = cfg.productWiseTaxPrint;
      _draftReceiptShowUserName = cfg.showUserName;
      _draftReceiptShowUserRole = cfg.effectiveShowUserRole;
      _draftReceiptShowCustomerName = cfg.showCustomerName;
      _draftReceiptShowProductWithModifier = cfg.showProductWithModifier;
      _draftReceiptShowProductTaxInSummary = cfg.showProductTaxInSummary;
      _draftReceiptProductWiseTaxPrint = cfg.productWiseTaxPrint;
      _isLoadingPrintReceipt = false;
    });
  }

  Future<void> _savePrintReceiptSettings() async {
    setState(() {
      _isSavingPrintReceipt = true;
      _printReceiptFeedback = null;
    });

    final effectiveRole = _draftReceiptShowUserName && _draftReceiptShowUserRole;
    final ok = await SettingsService.instance.setOrderReceiptDisplaySettings(
      showUserName: _draftReceiptShowUserName,
      showUserRole: effectiveRole,
      showCustomerName: _draftReceiptShowCustomerName,
      showProductWithModifier: _draftReceiptShowProductWithModifier,
      showProductTaxInSummary: _draftReceiptShowProductTaxInSummary,
      productWiseTaxPrint: _draftReceiptProductWiseTaxPrint,
    );
    if (!mounted) return;

    setState(() {
      _isSavingPrintReceipt = false;
      if (ok) {
        _savedReceiptShowUserName = _draftReceiptShowUserName;
        _savedReceiptShowUserRole = effectiveRole;
        _savedReceiptShowCustomerName = _draftReceiptShowCustomerName;
        _savedReceiptShowProductWithModifier =
            _draftReceiptShowProductWithModifier;
        _savedReceiptShowProductTaxInSummary =
            _draftReceiptShowProductTaxInSummary;
        _savedReceiptProductWiseTaxPrint = _draftReceiptProductWiseTaxPrint;
        _draftReceiptShowUserRole = effectiveRole;
        _printReceiptFeedback = const _CardFeedback(
          'Print Receipt settings saved locally on this terminal.',
        );
      } else {
        _printReceiptFeedback = const _CardFeedback(
          'Could not save Print Receipt settings. Please try again.',
          isError: true,
        );
      }
    });
  }

  // ══════════════════════════════════════════════════
  //  LABEL PRINTING SETTINGS & BARCODE LABEL PRINTING SETTINGS
  // ══════════════════════════════════════════════════

  Future<void> _loadLabelPrintingSettings() async {
    final cfg = await SettingsService.instance.getLabelPrintingSettings();
    if (!mounted) return;
    setState(() {
      _savedLabelShowModifiers = cfg.showModifiers;
      _savedLabelShowModifierPrice = cfg.showModifierPrice;
      _draftLabelShowModifiers = cfg.showModifiers;
      _draftLabelShowModifierPrice = cfg.showModifierPrice;
      _isLoadingLabelPrinting = false;
    });
  }

  Future<void> _saveLabelPrintingSettings() async {
    setState(() {
      _isSavingLabelPrinting = true;
      _labelPrintingFeedback = null;
    });

    final ok = await SettingsService.instance.setLabelPrintingSettings(
      showModifiers: _draftLabelShowModifiers,
      showModifierPrice: _draftLabelShowModifierPrice,
    );
    if (!mounted) return;

    setState(() {
      _isSavingLabelPrinting = false;
      if (ok) {
        _savedLabelShowModifiers = _draftLabelShowModifiers;
        _savedLabelShowModifierPrice = _draftLabelShowModifierPrice;
        _labelPrintingFeedback = const _CardFeedback(
          'Label Printing settings saved locally on this terminal.',
        );
      } else {
        _labelPrintingFeedback = const _CardFeedback(
          'Could not save Label Printing settings. Please try again.',
          isError: true,
        );
      }
    });
  }

  Future<void> _loadBarcodeLabelPrintingSettings() async {
    final cfg =
        await SettingsService.instance.getBarcodeLabelPrintingSettings();
    if (!mounted) return;
    setState(() {
      _savedBarcodeLabelShowPrice = cfg.showProductPrice;
      _draftBarcodeLabelShowPrice = cfg.showProductPrice;
      _isLoadingBarcodeLabelPrinting = false;
    });
  }

  Future<void> _saveBarcodeLabelPrintingSettings() async {
    setState(() {
      _isSavingBarcodeLabelPrinting = true;
      _barcodeLabelPrintingFeedback = null;
    });

    final ok = await SettingsService.instance.setBarcodeLabelPrintingSettings(
      showProductPrice: _draftBarcodeLabelShowPrice,
    );
    if (!mounted) return;

    setState(() {
      _isSavingBarcodeLabelPrinting = false;
      if (ok) {
        _savedBarcodeLabelShowPrice = _draftBarcodeLabelShowPrice;
        _barcodeLabelPrintingFeedback = const _CardFeedback(
          'Barcode Label Printing settings saved locally on this terminal.',
        );
      } else {
        _barcodeLabelPrintingFeedback = const _CardFeedback(
          'Could not save Barcode Label Printing settings. Please try again.',
          isError: true,
        );
      }
    });
  }

  // ══════════════════════════════════════════════════
  //  CARD 2 — FLOOR & TABLE MANAGEMENT
  // ══════════════════════════════════════════════════

  Future<void> _loadFloors() async {
    setState(() => _isLoadingFloors = true);
    _loadQrOrderType();
    final res = await FloorTableService.instance.getFloors();
    if (!mounted) return;

    final loaded = res['success'] == true ? res['floors'] as List<FloorModel> : <FloorModel>[];

    // Keep the current floor selected across a refresh when it still exists.
    FloorModel? nextSelection;
    if (loaded.isNotEmpty) {
      nextSelection = loaded.firstWhere(
        (f) => f.id == _selectedFloor?.id,
        orElse: () => loaded.first,
      );
    }

    setState(() {
      _floors = loaded;
      _selectedFloor = nextSelection;
      if (_selectedFpFloor == null && loaded.isNotEmpty) {
        _selectedFpFloor = loaded.first;
      }
      _isLoadingFloors = false;
      if (res['success'] != true) {
        _floorFeedback = const _CardFeedback('Could not load floors.', isError: true);
      }
    });

    if (nextSelection != null) {
      _loadTablesForFloor(nextSelection.id);
    } else {
      setState(() => _tables = []);
    }
  }

  Future<void> _loadTablesForFloor(int floorId) async {
    setState(() => _isLoadingTables = true);
    final res = await FloorTableService.instance.getTables(floorId: floorId);
    if (!mounted) return;

    setState(() {
      _isLoadingTables = false;
      if (res['success'] == true) {
        _tables = res['tables'] as List<TableModel>;
      } else {
        _floorFeedback = const _CardFeedback('Could not load tables.', isError: true);
      }
    });
  }

  void _setFloorFeedback(String message, {bool isError = false}) {
    if (!mounted) return;
    setState(() => _floorFeedback = _CardFeedback(message, isError: isError));
  }

  // ── Floor & Table shared dialog helper ──

  void _openNameInputDialog({
    required String title,
    IconData? titleIcon,
    String? subtitle,
    required String hintText,
    String initialValue = '',
    required String submitLabel,
    required Future<Map<String, dynamic>> Function(String value) onSubmit,
    required void Function(String value, Map<String, dynamic> res) onSuccess,
  }) {
    final ctrl = TextEditingController(text: initialValue);
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        var isSaving = false;
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) => AlertDialog(
            backgroundColor: Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: titleIcon != null
                ? Row(
                    children: [
                      Icon(titleIcon, color: AppConstants.posGreen, size: 22),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          title,
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  )
                : Text(
                    title,
                    style: GoogleFonts.inter(
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (subtitle != null) ...[
                  Text(
                    subtitle,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 10),
                ],
                TextFormField(
                  controller: ctrl,
                  autofocus: initialValue.isEmpty,
                  enabled: !isSaving,
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    color: AppConstants.posTextDark,
                    fontWeight: FontWeight.w600,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  decoration: InputDecoration(
                    hintText: hintText,
                    hintStyle: GoogleFonts.inter(
                      fontSize: 14,
                      color: AppConstants.posTextLight,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    filled: true,
                    fillColor: const Color(0xFFF9FAFB),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppConstants.posBorderMedium),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: AppConstants.posBorderMedium),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(
                        color: AppConstants.posGreen,
                        width: 1.5,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(dialogCtx),
                child: Text(
                  'Cancel',
                  style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              ElevatedButton(
                onPressed: isSaving
                    ? null
                    : () async {
                        final value = ctrl.text.trim();
                        if (value.isEmpty) return;
                        setDialogState(() => isSaving = true);

                        late final Map<String, dynamic> res;
                        try {
                          res = await onSubmit(value);
                        } catch (e) {
                          res = ApiErrorHelper.fromException(e);
                        }

                        if (!dialogCtx.mounted) return;
                        if (res['success'] == true) {
                          Navigator.pop(dialogCtx);
                          if (mounted) onSuccess(value, res);
                        } else {
                          setDialogState(() => isSaving = false);
                          await showApiErrorPopupFromResult(dialogCtx, res);
                        }
                      },
                style: ElevatedButton.styleFrom(backgroundColor: AppConstants.posGreen),
                child: isSaving
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Text(
                        submitLabel,
                        style: GoogleFonts.inter(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ── Floor dialogs ──

  void _openAddFloorDialog() {
    _openNameInputDialog(
      title: 'Create New Floor',
      titleIcon: Icons.domain_add_rounded,
      subtitle: 'Enter floor name (e.g. Ground Floor, VIP Area, Outdoor):',
      hintText: 'Floor name',
      submitLabel: 'Create Floor',
      onSubmit: FloorTableService.instance.addFloor,
      onSuccess: (name, _) {
        _setFloorFeedback('Floor "$name" created successfully.');
        _loadFloors();
      },
    );
  }

  void _openEditFloorDialog(FloorModel floor) {
    _openNameInputDialog(
      title: 'Edit Floor Name',
      hintText: 'Floor name',
      initialValue: floor.name,
      submitLabel: 'Save Changes',
      onSubmit: (name) => FloorTableService.instance.updateFloor(floor.id, name),
      onSuccess: (_, _) {
        _setFloorFeedback('Floor updated successfully.');
        _loadFloors();
      },
    );
  }

  void _confirmDeleteFloor(FloorModel floor) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete Floor',
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w700,
            fontSize: 16,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        content: Text(
          'Are you sure you want to delete floor "${floor.name}"? All tables under this floor will also be deleted.',
          style: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel', style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']))),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              late final Map<String, dynamic> res;
              try {
                res = await FloorTableService.instance.deleteFloor(floor.id);
              } catch (e) {
                res = ApiErrorHelper.fromException(e);
              }
              if (!mounted) return;
              if (res['success'] == true) {
                _setFloorFeedback('Floor deleted successfully.');
                if (_selectedFloor?.id == floor.id) {
                  setState(() => _selectedFloor = null);
                }
                _loadFloors();
              } else {
                setState(() => _floorFeedback = null);
                await showApiErrorPopupFromResult(context, res);
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: AppConstants.posRed),
            child: Text('Delete', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          ),
        ],
      ),
    );
  }

  // ── Table dialogs ──

  void _openAddTableDialog() {
    if (_selectedFloor == null) return;
    final floorId = _selectedFloor!.id;
    _openNameInputDialog(
      title: 'Add Table to ${_selectedFloor!.name}',
      titleIcon: Icons.table_restaurant_rounded,
      subtitle: 'Enter Table Name / Number (e.g. Table 5, VIP 2):',
      hintText: 'e.g. Table 5',
      submitLabel: 'Add Table',
      onSubmit: (tableName) => FloorTableService.instance.addTable(
        floorId: floorId,
        tableName: tableName,
      ),
      onSuccess: (tableName, _) {
        _setFloorFeedback('Table "$tableName" added successfully.');
        if (_selectedFloor != null) _loadTablesForFloor(_selectedFloor!.id);
      },
    );
  }

  void _openEditTableDialog(TableModel table) {
    _openNameInputDialog(
      title: 'Edit Table Details',
      hintText: 'Table name',
      initialValue: table.tableName,
      submitLabel: 'Save Changes',
      onSubmit: (name) => FloorTableService.instance.updateTable(
        id: table.id,
        tableName: name,
      ),
      onSuccess: (_, _) {
        _setFloorFeedback('Table details updated successfully.');
        if (_selectedFloor != null) _loadTablesForFloor(_selectedFloor!.id);
      },
    );
  }

  void _confirmDeleteTable(TableModel table) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete Table',
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w700,
            fontSize: 16,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        content: Text(
          'Are you sure you want to delete table "${table.tableName}"?',
          style: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancel', style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']))),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              late final Map<String, dynamic> res;
              try {
                res = await FloorTableService.instance.deleteTable(table.id);
              } catch (e) {
                res = ApiErrorHelper.fromException(e);
              }
              if (!mounted) return;
              if (res['success'] == true) {
                _setFloorFeedback('Table deleted successfully.');
                if (_selectedFloor != null) _loadTablesForFloor(_selectedFloor!.id);
              } else {
                setState(() => _floorFeedback = null);
                await showApiErrorPopupFromResult(context, res);
              }
            },
            style: ElevatedButton.styleFrom(backgroundColor: AppConstants.posRed),
            child: Text('Delete', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          ),
        ],
      ),
    );
  }

  Future<void> _openTableQRDialog(TableModel table) async {
    bool isPrinting = false;
    final bizId = (table.businessId != null && table.businessId!.isNotEmpty)
        ? table.businessId!
        : (FloorPlanState.instance.currentBusinessId.isNotEmpty
            ? FloorPlanState.instance.currentBusinessId
            : await SettingsService.resolveCurrentBusinessId());
    final baseUrl = _savedSmartOrderingUrl.isNotEmpty ? _savedSmartOrderingUrl : 'https://smart-ordering.iqpos.in';
    final fallbackUrl = SettingsService.buildSmartOrderingUrl(
      baseUrl: baseUrl,
      tableId: table.id,
      businessId: bizId,
    );

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => FutureBuilder<Map<String, dynamic>?>(
          future: SettingsService.instance.getTableQR(table.id, businessId: bizId),
          builder: (context, snapshot) {
            final data = snapshot.data;
            final qrUrl = data?['qr_url'] ?? fallbackUrl;
            final qrDataUrl = data?['qr_data_url'] as String?;

            return AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              title: Row(
                children: [
                  const Icon(Icons.qr_code_2_rounded, color: AppConstants.posGreen, size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${table.tableName} — Smart Ordering QR',
                          style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          'Floor: ${_selectedFloor?.name ?? "Floor"} · Unique ID: #${table.id}',
                          style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20, color: AppConstants.posTextMedium),
                    onPressed: () => Navigator.pop(ctx),
                    splashRadius: 18,
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.05),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: snapshot.connectionState == ConnectionState.waiting
                        ? const SizedBox(
                            width: 180,
                            height: 180,
                            child: Center(child: CircularProgressIndicator(color: AppConstants.posGreen)),
                          )
                        : qrDataUrl != null && qrDataUrl.contains(',')
                            ? Image.memory(
                                base64Decode(qrDataUrl.split(',').last),
                                width: 180,
                                height: 180,
                                fit: BoxFit.contain,
                              )
                            : QrCodeView(
                                data: qrUrl,
                                size: 180,
                              ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Scan this QR code with a smartphone camera to view the menu and place orders directly for ${table.tableName}.',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppConstants.posTextMedium,
                      height: 1.4,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
              actions: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Left corner: Export Table
                    ElevatedButton.icon(
                      onPressed: () async {
                        final res = await TableQrPdfService.instance.exportToFile(
                          tables: [table],
                          baseUrl: qrUrl.split('?').first,
                          businessId: bizId,
                        );
                        if (ctx.mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(res.success
                                  ? 'Table QR PDF exported to: ${res.path}'
                                  : (res.error ?? 'Export failed')),
                              backgroundColor: res.success ? AppConstants.posGreenDark : AppConstants.posRed,
                              duration: const Duration(seconds: 4),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.picture_as_pdf_rounded, size: 16, color: Colors.white),
                      label: Text('Export Table', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF0F766E),
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                    // Right corner: Print QR (visible only when Smart Ordering module is enabled)
                    if (BusinessModuleService.instance.isSmartOrderingEnabled())
                      ElevatedButton.icon(
                        onPressed: isPrinting
                            ? null
                            : () async {
                              setDialogState(() => isPrinting = true);
                              try {
                                Uint8List? qrImageBytes;
                                if (qrDataUrl != null && qrDataUrl.contains(',')) {
                                  try {
                                    qrImageBytes = base64Decode(qrDataUrl.split(',').last);
                                  } catch (_) {}
                                }
                                final bizName = await ReceiptService.resolveBusinessName() ?? 'IQ Restaurant POS';
                                final res = await PrinterService.instance.printQrPlacard(
                                  title: table.tableName,
                                  subtitle: 'Floor: ${_selectedFloor?.name ?? "Floor"}',
                                  qrUrl: qrUrl,
                                  qrImageBytes: qrImageBytes,
                                  restaurantName: bizName,
                                  placardType: 'SMART ORDERING TABLE PLACARD',
                                  instructionText: 'Scan to view menu & place orders for ${table.tableName}',
                                );
                                if (ctx.mounted) {
                                  Navigator.pop(ctx);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(res.success
                                          ? '✅ Table QR sent directly to printer (${res.printerName ?? "Printer"}).'
                                          : (res.error ?? 'Failed to send to printer.')),
                                      backgroundColor: res.success ? AppConstants.posGreenDark : AppConstants.posRed,
                                      duration: const Duration(seconds: 4),
                                    ),
                                  );
                                }
                              } catch (e) {
                                if (ctx.mounted) {
                                  setDialogState(() => isPrinting = false);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text('Printing error: $e'),
                                      backgroundColor: AppConstants.posRed,
                                      duration: const Duration(seconds: 4),
                                    ),
                                  );
                                }
                              }
                            },
                      icon: isPrinting
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.print_rounded, size: 16, color: Colors.white),
                      label: Text(
                        isPrinting ? 'Printing…' : 'Print QR',
                        style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppConstants.posGreen,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Future<void> _exportTablesQrPdf() async {
    if (_tables.isEmpty) {
      _setFloorFeedback('No tables available to export.', isError: true);
      return;
    }

    final bizId = FloorPlanState.instance.currentBusinessId.isNotEmpty
        ? FloorPlanState.instance.currentBusinessId
        : await SettingsService.resolveCurrentBusinessId();
    final res = await TableQrPdfService.instance.exportToFile(
      tables: _tables,
      businessId: bizId,
    );

    if (res.success) {
      _setFloorFeedback('Exported ${res.tablesCount} Table QR Codes to: ${res.path}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Table QR Code PDF saved inside Downloads/IQ POS/Table QR Codes/'),
            backgroundColor: AppConstants.posGreenDark,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } else {
      _setFloorFeedback(res.error ?? 'Export failed', isError: true);
    }
  }

  // ══════════════════════════════════════════════════
  //  CARD 3 — TAX PERCENTAGE
  // ══════════════════════════════════════════════════

  Future<void> _loadTaxSettings() async {
    setState(() => _isLoadingTax = true);
    final tax = await SettingsService.instance.getTaxPercentage();
    final allowed = await SettingsService.instance.getProductBasedTaxAllowed() ||
        BusinessModuleService.instance.isProductTaxEnabled();
    final ptEnabled = await SettingsService.instance.getProductBasedTaxEnabled();
    final ptMode = await SettingsService.instance.getTaxMode();
    if (!mounted) return;
    setState(() {
      _savedTaxPercentage = tax;
      _taxCtrl.text = tax.toStringAsFixed(1);
      _taxAllowed = allowed;
      _savedProductBasedTaxEnabled = allowed && ptEnabled;
      _draftProductBasedTaxEnabled = allowed && ptEnabled;
      _syncedTaxMode = ptMode;
      _isLoadingTax = false;
    });
  }

  double? get _draftTax => double.tryParse(_taxCtrl.text.trim());

  bool get _isTaxDirty {
    final draft = _draftTax;
    final pctDirty = draft != null && (draft - _savedTaxPercentage).abs() > 0.001;
    final ptDirty = _taxAllowed && (_draftProductBasedTaxEnabled != _savedProductBasedTaxEnabled);
    return pctDirty || ptDirty;
  }

  Future<void> _saveTaxSettings() async {
    final draft = _draftTax;
    if (draft == null || draft < 0 || draft > 100) {
      setState(() => _taxFeedback = const _CardFeedback(
            'Enter a tax percentage between 0 and 100.',
            isError: true,
          ));
      return;
    }

    setState(() {
      _isSavingTax = true;
      _taxFeedback = null;
    });

    late Map<String, dynamic> res;
    try {
      res = await SettingsService.instance.saveTaxPercentage(draft);
      if (res['success'] == true &&
          _taxAllowed &&
          _draftProductBasedTaxEnabled != _savedProductBasedTaxEnabled) {
        res = await SettingsService.instance
            .setProductBasedTaxEnabled(_draftProductBasedTaxEnabled);
      }
    } catch (e) {
      res = ApiErrorHelper.fromException(e);
    }
    if (!mounted) return;

    if (res['success'] == true) {
      setState(() {
        _isSavingTax = false;
        _savedTaxPercentage = draft;
        _taxCtrl.text = draft.toStringAsFixed(1);
        _savedProductBasedTaxEnabled = _taxAllowed && _draftProductBasedTaxEnabled;
        _syncedProductBasedTaxEnabled = _savedProductBasedTaxEnabled;
        _syncedTaxMode = SettingsService.deriveTaxMode(
          activeTaxGroup: _syncedActiveTaxGroup,
          productBasedTaxAllowed: _taxAllowed,
          productBasedTaxEnabled: _savedProductBasedTaxEnabled,
        );
        _taxFeedback = _CardFeedback(
          _taxAllowed
              ? 'Tax settings saved — ${draft.toStringAsFixed(1)}% · Product Tax ${_savedProductBasedTaxEnabled ? 'ON' : 'OFF'}.'
              : 'Tax rate saved — ${draft.toStringAsFixed(1)}%.',
        );
      });
    } else {
      setState(() {
        _isSavingTax = false;
        _taxFeedback = null;
        _draftProductBasedTaxEnabled = _savedProductBasedTaxEnabled;
      });
      await showApiErrorPopupFromResult(context, res);
    }
  }

  // ══════════════════════════════════════════════════
  //  CARD 4 — SMART ORDERING & CUSTOMER SETTINGS
  // ══════════════════════════════════════════════════

  Future<void> _loadSmartOrderingSettings() async {
    setState(() => _isLoadingSmartOrdering = true);
    try {
      // Single round-trip: both values come from the same /api/settings
      // response. Calling them separately meant two sequential 10-second
      // timeouts — up to 20 s of spinner before Card 4 would ever appear.
      final result = await SettingsService.instance.getSmartOrderingSettings();
      if (!mounted) return;
      setState(() {
        _savedRegisterWithPassword = result.registerWithPassword;
        _draftRegisterWithPassword = result.registerWithPassword;
        _savedSmartOrderingUrl = result.smartOrderingUrl;
        _smartOrderingUrlCtrl.text = result.smartOrderingUrl;
        _savedShowPrintQrInCart = result.showPrintQrInCart;
        _draftShowPrintQrInCart = result.showPrintQrInCart;
        _isLoadingSmartOrdering = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoadingSmartOrdering = false;
        _smartOrderingFeedback = const _CardFeedback(
          'Could not load Smart Ordering settings.',
          isError: true,
        );
      });
    }
  }


  bool get _isSmartOrderingDirty {
    return _draftRegisterWithPassword != _savedRegisterWithPassword ||
        _smartOrderingUrlCtrl.text.trim() != _savedSmartOrderingUrl ||
        _draftShowPrintQrInCart != _savedShowPrintQrInCart;
  }

  Future<void> _saveSmartOrderingSettings() async {
    setState(() {
      _isSavingSmartOrdering = true;
      _smartOrderingFeedback = null;
    });

    late final Map<String, dynamic> res;
    try {
      res = await SettingsService.instance.saveSmartOrderingSettings(
        registerWithPassword: _draftRegisterWithPassword,
        smartOrderingUrl: _smartOrderingUrlCtrl.text.trim(),
        showPrintQrInCart: _draftShowPrintQrInCart,
      );
    } catch (e) {
      res = ApiErrorHelper.fromException(e);
    }

    if (!mounted) return;
    if (res['success'] == true) {
      setState(() {
        _isSavingSmartOrdering = false;
        _savedRegisterWithPassword = _draftRegisterWithPassword;
        _savedSmartOrderingUrl = _smartOrderingUrlCtrl.text.trim();
        _savedShowPrintQrInCart = _draftShowPrintQrInCart;
        _smartOrderingFeedback = const _CardFeedback('Smart Ordering settings saved successfully.');
      });
    } else {
      setState(() {
        _isSavingSmartOrdering = false;
        _smartOrderingFeedback = null;
      });
      await showApiErrorPopupFromResult(context, res);
    }
  }

  // ══════════════════════════════════════════════════
  //  CARD 6 — ROUND-OFF CONFIGURATION
  // ══════════════════════════════════════════════════

  Future<void> _loadRoundOffSettings() async {
    setState(() => _isLoadingRoundOff = true);
    final settings = await SettingsService.instance.getRoundOffSettings();
    if (!mounted) return;
    setState(() {
      _isLoadingRoundOff = false;
      _savedRoundOffEnabled = settings.enabled;
      _draftRoundOffEnabled = settings.enabled;
      _savedRoundOffType = settings.type;
      _draftRoundOffType = settings.type;
      _savedRoundOffValue = settings.value;
      _draftRoundOffValue = settings.value;
    });
  }

  Future<void> _saveRoundOffSettings() async {
    setState(() {
      _isSavingRoundOff = true;
      _roundOffFeedback = null;
    });

    late final Map<String, dynamic> res;
    try {
      res = await SettingsService.instance.setRoundOffSettings(
        enabled: _draftRoundOffEnabled,
        type: _draftRoundOffType,
        value: _draftRoundOffValue,
      );
    } catch (e) {
      res = ApiErrorHelper.fromException(e);
    }

    if (!mounted) return;
    if (res['success'] == true) {
      setState(() {
        _isSavingRoundOff = false;
        _savedRoundOffEnabled = _draftRoundOffEnabled;
        _savedRoundOffType = _draftRoundOffType;
        _savedRoundOffValue = _draftRoundOffValue;
        _roundOffFeedback =
            const _CardFeedback('Round-Off configuration saved and synchronized.');
      });
    } else {
      setState(() {
        _isSavingRoundOff = false;
        _roundOffFeedback = null;
      });
      await showApiErrorPopupFromResult(context, res);
    }
  }

  // ══════════════════════════════════════════════════
  //  CARD 7 — CUSTOMER POINTS CONFIGURATION
  // ══════════════════════════════════════════════════

  Future<void> _loadPointsSettings() async {
    setState(() => _isLoadingPoints = true);
    final cfg = await SettingsService.instance.getPointsSettings();
    if (!mounted) return;
    setState(() {
      _isLoadingPoints = false;
      _savedPointsValue = cfg.pointsValue;
      _savedPointsMinOrder = cfg.minOrderAmount;
      _savedPointsRedeemAmount = cfg.redeemAmount;
      _pointsValueCtrl.text = cfg.pointsValue.toString();
      _pointsMinOrderCtrl.text = cfg.minOrderAmount.toStringAsFixed(2);
      _pointsRedeemAmountCtrl.text = cfg.redeemAmount.toStringAsFixed(2);
    });
  }

  Future<void> _savePointsSettings() async {
    final ptsRaw = _pointsValueCtrl.text.trim();
    final minRaw = _pointsMinOrderCtrl.text.trim();
    final redeemRaw = _pointsRedeemAmountCtrl.text.trim();

    final ptsVal = int.tryParse(ptsRaw);
    final minAmt = double.tryParse(minRaw);
    final redeemAmt = double.tryParse(redeemRaw);

    if (ptsVal == null || ptsVal < 0) {
      setState(() {
        _pointsFeedback = const _CardFeedback(
          'Points Value must be a non-negative whole number (e.g. 100).',
          isError: true,
        );
      });
      return;
    }
    if (minAmt == null || !minAmt.isFinite || minAmt < 0) {
      setState(() {
        _pointsFeedback = const _CardFeedback(
          'Minimum Order Amount must be 0 or greater (e.g. 10).',
          isError: true,
        );
      });
      return;
    }
    if (redeemAmt == null || !redeemAmt.isFinite || redeemAmt <= 0) {
      setState(() {
        _pointsFeedback = const _CardFeedback(
          'Points Redemption Amount must be greater than 0 (e.g. 1, 1.25, 0.50).',
          isError: true,
        );
      });
      return;
    }

    setState(() {
      _isSavingPoints = true;
      _pointsFeedback = null;
    });

    late final Map<String, dynamic> res;
    try {
      res = await SettingsService.instance.setPointsSettings(
        pointsValue: ptsVal,
        minOrderAmount: minAmt,
        redeemAmount: redeemAmt,
      );
    } catch (e) {
      res = ApiErrorHelper.fromException(e);
    }

    if (!mounted) return;
    if (res['success'] == true) {
      setState(() {
        _isSavingPoints = false;
        _savedPointsValue = ptsVal;
        _savedPointsMinOrder = double.parse(minAmt.toStringAsFixed(2));
        _savedPointsRedeemAmount = double.parse(redeemAmt.toStringAsFixed(2));
        _pointsValueCtrl.text = _savedPointsValue.toString();
        _pointsMinOrderCtrl.text = _savedPointsMinOrder.toStringAsFixed(2);
        _pointsRedeemAmountCtrl.text = _savedPointsRedeemAmount.toStringAsFixed(2);
        _pointsFeedback = const _CardFeedback(
          'Customer Points configuration saved and synchronized.',
        );
        _loadSyncSettingsStatus();
      });
    } else {
      setState(() {
        _isSavingPoints = false;
        _pointsFeedback = null;
      });
      await showApiErrorPopupFromResult(context, res);
    }
  }

  // ══════════════════════════════════════════════════
  //  BUILD
  // ══════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BusinessModuleConfig>(
      valueListenable: BusinessModuleService.instance.configNotifier,
      builder: (context, moduleConfig, _) {
        return Container(
          color: AppConstants.posBackground,
          child: Column(
            children: [
              _buildHeader(),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final isWide = constraints.maxWidth >= 960;
                    if (!isWide) {
                      return Column(
                        children: [
                          _buildTopNavStrip(),
                          Expanded(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  _buildActiveCategoryHeaderBanner(),
                                  const SizedBox(height: 18),
                                  _buildActiveCategoryContent(),
                                  const SizedBox(height: 28),
                                  _buildRestartButton(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    }

                    // Wide / POS Tablet Landscape / Desktop Layout:
                    // Left: Selected Settings section (Expanded)
                    // Right: Neat, card-based navigation section (width 330px)
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Main Settings Content Area (Left)
                        Expanded(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(28),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildActiveCategoryHeaderBanner(),
                                const SizedBox(height: 20),
                                _buildActiveCategoryContent(),
                              ],
                            ),
                          ),
                        ),

                        // Card-Based Navigation Section (Right Side)
                        Container(
                          width: 330,
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            border: Border(
                              left: BorderSide(color: AppConstants.posBorder),
                            ),
                          ),
                          child: _buildRightNavPanel(),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // ── ACTIVE CATEGORY CONTENT ──
  Widget _buildActiveCategoryContent() {
    switch (_effectiveActiveCategory) {
      case SettingsCategory.syncSettings:
        // Move Tax Percentage and Round-Off Settings into the Sync Settings section
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildSyncSettingsCard(),
            const SizedBox(height: 24),
            _buildTaxSettingsCard(),
            const SizedBox(height: 24),
            _buildRoundOffSettingsCard(),
            const SizedBox(height: 24),
            _buildPointsSettingsCard(),
          ],
        );
      case SettingsCategory.gridLayout:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildProductGridSettingsCard(),
            const SizedBox(height: 24),
            _buildViewOrdersSettingsCard(),
          ],
        );
      case SettingsCategory.printReceiptSettings:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildPrintReceiptSettingsCard(),
            const SizedBox(height: 24),
            _buildLabelPrintingSettingsCard(),
            const SizedBox(height: 24),
            _buildBarcodeLabelPrintingSettingsCard(),
          ],
        );
      case SettingsCategory.floorTableManagement:
        if (!BusinessModuleService.instance.isDineInEnabled()) {
          return _buildSyncSettingsCard();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildFloorAndTableManagementCard(),
            const SizedBox(height: 24),
            _buildFloorPlanSettingsCard(),
          ],
        );
      case SettingsCategory.smartOrdering:
        if (!BusinessModuleService.instance.isSmartOrderingEnabled()) {
          return _buildSyncSettingsCard();
        }
        return _buildSmartOrderingCard();
      case SettingsCategory.emailSettings:
        if (!BusinessModuleService.instance.isEmailConfigEnabled()) {
          return _buildSyncSettingsCard();
        }
        return _buildEmailSettingsCard();
      case SettingsCategory.offlineModeSettings:
        if (!BusinessModuleService.instance.isOnlineModeEnabled()) {
          return _buildSyncSettingsCard();
        }
        return _buildOfflineModeSettingsCard();
      case SettingsCategory.pendingEmergencyTrain:
        return _buildPendingEmergencyTrainCard();
    }
  }

  // ── ACTIVE CATEGORY HEADER BANNER ──
  Widget _buildActiveCategoryHeaderBanner() {
    final visible = _visibleCategories;
    final activeIdx = visible.indexWhere(
      (opt) => opt.category == _effectiveActiveCategory,
    );
    final activePos = activeIdx >= 0 ? activeIdx + 1 : 1;
    final activeMeta = activeIdx >= 0 ? visible[activeIdx] : visible.first;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(activeMeta.icon, color: AppConstants.posGreenDark, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  activeMeta.title,
                  style: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ),
                ),
                Text(
                  activeMeta.subtitle,
                  style: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 11.5,
                    color: AppConstants.posTextMedium,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFF3F4F6),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              'Section $activePos of ${visible.length}',
              style: const TextStyle(
                fontFamily: 'Inter',
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextMedium,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── RIGHT-SIDE CARD-BASED NAVIGATION PANEL ──
  Widget _buildRightNavPanel() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Navigation Section Header
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(
              bottom: BorderSide(color: Color(0xFFF0F0F0)),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppConstants.posGreenBorder),
                ),
                child: const Icon(
                  Icons.tune_rounded,
                  color: AppConstants.posGreenDark,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Settings Categories',
                      style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ),
                    ),
                    Text(
                      'Select a section to configure',
                      style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 11.5,
                        color: AppConstants.posTextMedium,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Scrollable list of category cards
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            itemCount: _visibleCategories.length,
            separatorBuilder: (_, _) => const SizedBox(height: 7),
            itemBuilder: (context, index) {
              final option = _visibleCategories[index];
              return _buildNavCard(option);
            },
          ),
        ),

        // Restart Application Action Button
        Container(
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            color: Color(0xFFF9FAFB),
            border: Border(top: BorderSide(color: AppConstants.posBorder)),
          ),
          child: _buildRestartButton(),
        ),
      ],
    );
  }

  // ── RESTART APPLICATION BUTTON & DIALOG ──
  Widget _buildRestartButton() {
    return SizedBox(
      width: double.infinity,
      height: 44,
      child: ElevatedButton.icon(
        key: const ValueKey('restart_app_button'),
        onPressed: _showRestartConfirmationDialog,
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFFDC2626), // Clean crimson red
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        ),
        icon: const Icon(Icons.restart_alt_rounded, size: 20),
        label: const Text(
          'Restart',
          style: TextStyle(
            fontFamily: 'Inter',
            fontSize: 14,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.1,
          ),
        ),
      ),
    );
  }

  Future<void> _showRestartConfirmationDialog() async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          key: const ValueKey('restart_confirmation_card'),
          constraints: const BoxConstraints(maxWidth: 400),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEE2E2),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(
                        Icons.restart_alt_rounded,
                        color: Color(0xFFDC2626),
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Restart Application',
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posTextDark,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Text(
                  'Are you sure you want to restart the application? The app will completely reinitialize all components, synchronize settings & modules, and return to the Quick Sale screen.',
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 13.5,
                    color: AppConstants.posTextMedium,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 22),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      key: const ValueKey('cancel_restart_button'),
                      onPressed: () => Navigator.of(ctx).pop(false),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      ),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posTextMedium,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton(
                      key: const ValueKey('confirm_restart_button'),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFDC2626),
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      child: const Text(
                        'Restart',
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (confirmed == true && mounted) {
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (_) => const AppRestartLoadingScreen(targetRoute: '/main'),
        ),
        (route) => false,
      );
    }
  }

  // ── NAVIGATION CARD WIDGET ──
  Widget _buildNavCard(_SettingsNavOption option) {
    final isSelected = _effectiveActiveCategory == option.category;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('nav_card_${option.category.name}'),
        onTap: () {
          setState(() {
            _activeCategory = option.category;
          });
        },
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFFF0FDF4) : Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isSelected ? AppConstants.posGreen : const Color(0xFFE5E7EB),
              width: isSelected ? 1.8 : 1.0,
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: AppConstants.posGreen.withValues(alpha: 0.12),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : [
                    const BoxShadow(
                      color: Color(0x05000000),
                      blurRadius: 4,
                      offset: Offset(0, 1),
                    ),
                  ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Category Icon
              Container(
                width: 36,
                height: 36,
                margin: const EdgeInsets.only(top: 2),
                decoration: BoxDecoration(
                  color: isSelected ? AppConstants.posGreen : const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  option.icon,
                  size: 18,
                  color: isSelected ? Colors.white : const Color(0xFF4B5563),
                ),
              ),
              const SizedBox(width: 12),

              // Title and Subtitle
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      option.title,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                        fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                        color: isSelected ? AppConstants.posGreenDark : AppConstants.posTextDark,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      option.subtitle,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: isSelected ? const Color(0xFF166534) : AppConstants.posTextLight,
                        height: 1.2,
                      ),
                    ),
                  ],
                ),
              ),

              // Trailing chevron
              Padding(
                padding: const EdgeInsets.only(top: 8, left: 4),
                child: Icon(
                  Icons.arrow_forward_ios_rounded,
                  size: 13,
                  color: isSelected ? AppConstants.posGreen : const Color(0xFFD1D5DB),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── TOP NAVIGATION STRIP (for narrower screens) ──
  Widget _buildTopNavStrip() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          bottom: BorderSide(color: Color(0xFFE5E7EB)),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        child: Row(
          children: [
            for (final option in _visibleCategories) ...[
              _buildTopNavChip(option),
              const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTopNavChip(_SettingsNavOption option) {
    final isSelected = _effectiveActiveCategory == option.category;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('nav_card_${option.category.name}'),
        onTap: () {
          setState(() {
            _activeCategory = option.category;
          });
        },
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFFF0FDF4) : const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? AppConstants.posGreen : const Color(0xFFE5E7EB),
              width: isSelected ? 1.6 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                option.icon,
                size: 16,
                color: isSelected ? AppConstants.posGreenDark : const Color(0xFF6B7280),
              ),
              const SizedBox(width: 8),
              Text(
                option.title,
                style: TextStyle(
                  fontFamily: 'Inter',
                  fontSize: 12.5,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  color: isSelected ? AppConstants.posGreenDark : AppConstants.posTextDark,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── HEADER ──
  Widget _buildHeader() {
    final activeMeta = _visibleCategories.firstWhere(
      (opt) => opt.category == _effectiveActiveCategory,
      orElse: () => _visibleCategories.first,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 18),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0))),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 6,
                  children: [
                    Text(
                      'Settings & POS Configuration',
                      style: const TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: AppConstants.posGreenLight,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppConstants.posGreenBorder),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(activeMeta.icon, size: 14, color: AppConstants.posGreenDark),
                          const SizedBox(width: 6),
                          Text(
                            activeMeta.title,
                            style: const TextStyle(
                              fontFamily: 'Inter',
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posGreenDark,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Select a category from the navigation list on the right to configure.',
                  style: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 13.5,
                    color: AppConstants.posTextMedium,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () {
              _loadGridSettings();
              _loadViewOrdersSettings();
              _loadFloors();
              _loadTaxSettings();
              _loadSmartOrderingSettings();
              _loadEmailSettings();
              _loadRoundOffSettings();
              _loadOfflineModeSettings();
            },
            icon: const Icon(Icons.refresh_rounded, color: Color(0xFF6B7280)),
            tooltip: 'Reload all sections',
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  SHARED CARD CHROME
  // ══════════════════════════════════════════════════

  Widget _configCard({
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? headerAction,
    required Widget child,
    Widget? footer,
  }) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: AppConstants.posGreen, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(fontSize: 18, fontWeight: FontWeight.w800, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
              if (headerAction != null) ...[const SizedBox(width: 12), headerAction],
            ],
          ),
          const SizedBox(height: 20),
          child,
          if (footer != null) ...[
            const SizedBox(height: 20),
            const Divider(height: 1, color: Color(0xFFF0F0F0)),
            const SizedBox(height: 16),
            footer,
          ],
        ],
      ),
    );
  }

  /// Footer with this card's own Save button and result message.
  Widget _cardFooter({
    required bool isDirty,
    required bool isSaving,
    required VoidCallback onSave,
    required _CardFeedback? feedback,
    String label = 'Save Changes',
  }) {
    return Row(
      children: [
        Expanded(
          child: feedback == null
              ? Text(
                  isDirty ? 'You have unsaved changes.' : 'All changes saved.',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: isDirty ? AppConstants.posOrange : AppConstants.posTextLight,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                )
              : _feedbackMessage(feedback),
        ),
        const SizedBox(width: 16),
        ElevatedButton(
          onPressed: (!isDirty || isSaving) ? null : onSave,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppConstants.posGreen,
            foregroundColor: Colors.white,
            disabledBackgroundColor: const Color(0xFFE5E7EB),
            disabledForegroundColor: AppConstants.posTextLight,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: isSaving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              : Text(label, style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
        ),
      ],
    );
  }

  Widget _feedbackMessage(_CardFeedback feedback) {
    final color = feedback.isError ? AppConstants.posRed : AppConstants.posGreenDark;
    return Row(
      children: [
        Icon(
          feedback.isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
          size: 16,
          color: color,
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            feedback.message,
            style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: color).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ],
    );
  }

  Widget _cardLoader() {
    return const SizedBox(
      height: 90,
      child: Center(child: CircularProgressIndicator(color: AppConstants.posGreen)),
    );
  }

  // ══════════════════════════════════════════════════
  //  CARD 0 — SYNC SETTINGS
  // ══════════════════════════════════════════════════

  Widget _buildSyncSettingsCard() {
    // Format the last-synced timestamp for display.
    String syncedAtLabel() {
      final dt = _lastSyncedSettingsAt;
      if (dt == null) return 'Never synced';
      final local = dt.toLocal();
      final h = local.hour.toString().padLeft(2, '0');
      final m = local.minute.toString().padLeft(2, '0');
      final d = local.day.toString().padLeft(2, '0');
      final mo = local.month.toString().padLeft(2, '0');
      return 'Last synced: $d/$mo/${local.year} $h:$m';
    }

    return _configCard(
      icon: Icons.sync_rounded,
      title: 'Sync Settings',
      subtitle:
          'Download Tables, Taxes, Floors, Payment Types, and Round-Off settings and store them locally in SharedPreferences.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Status chips ──
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _syncChip(
                icon: Icons.receipt_long_rounded,
                label: 'Taxes',
                value: _syncedTax != null
                    ? (_syncedActiveTaxGroup != null
                        ? '${_syncedActiveTaxGroup!.name} (${formatTaxPercentLabel(_syncedActiveTaxGroup!.totalPercentage)}%) · ${_syncedTaxCount ?? 0} tax${(_syncedTaxCount ?? 0) == 1 ? '' : 'es'}'
                        : (_syncedTaxGroupCount != null && _syncedTaxGroupCount! > 0
                            ? '${_syncedTax!.toStringAsFixed(1)}% fallback · ${_syncedTaxCount ?? 0} tax${(_syncedTaxCount ?? 0) == 1 ? '' : 'es'}, $_syncedTaxGroupCount group${_syncedTaxGroupCount == 1 ? '' : 's'}'
                            : (_syncedTaxCount != null && _syncedTaxCount! > 0
                                ? '${_syncedTax!.toStringAsFixed(1)}% · $_syncedTaxCount tax${_syncedTaxCount == 1 ? '' : 'es'}'
                                : '${_syncedTax!.toStringAsFixed(1)}%')))
                    : '\u2014',
                synced: _syncedTax != null,
              ),
              if (_syncedProductBasedTaxAllowed)
                _syncChip(
                  icon: Icons.sell_outlined,
                  label: 'Product-Based Tax',
                  value: _syncedProductBasedTaxEnabled
                      ? 'Enabled (${SettingsService.formatTaxModeLabel(_syncedTaxMode)})'
                      : 'Disabled (${SettingsService.formatTaxModeLabel(_syncedTaxMode)})',
                  synced: _lastSyncedSettingsAt != null,
                ),
              _syncChip(
                icon: Icons.domain_rounded,
                label: 'Floors',
                value: _syncedFloorCount != null
                    ? '$_syncedFloorCount floor${_syncedFloorCount == 1 ? '' : 's'}'
                    : '\u2014',
                synced: _syncedFloorCount != null,
              ),
              _syncChip(
                icon: Icons.table_bar_rounded,
                label: 'Tables',
                value: _syncedTableCount != null
                    ? '$_syncedTableCount table${_syncedTableCount == 1 ? '' : 's'}'
                    : '\u2014',
                synced: _syncedTableCount != null,
              ),
              _syncChip(
                icon: Icons.payments_rounded,
                label: 'Payment Types',
                value: _syncedPaymentMethodCount != null
                    ? '$_syncedPaymentMethodCount type${_syncedPaymentMethodCount == 1 ? '' : 's'}'
                    : '\u2014',
                synced: _syncedPaymentMethodCount != null,
              ),
              _syncChip(
                icon: Icons.print_rounded,
                label: 'LAN Printers',
                value: _syncedLanPrinterCount != null
                    ? '$_syncedLanPrinterCount printer${_syncedLanPrinterCount == 1 ? '' : 's'}'
                    : '\u2014',
                synced: _syncedLanPrinterCount != null,
              ),
              _syncChip(
                icon: Icons.price_change_outlined,
                label: 'Round-Off',
                value: _syncedRoundOffLabel ?? '\u2014',
                synced: _syncedRoundOffLabel != null,
              ),
              _syncChip(
                icon: Icons.stars_rounded,
                label: 'Points',
                value: _syncedPointsLabel ?? '\u2014',
                synced: _syncedPointsLabel != null,
              ),
            ],
          ),
          const SizedBox(height: 16),
          // ── Timestamp ──
          Row(
            children: [
              Icon(
                _lastSyncedSettingsAt != null
                    ? Icons.check_circle_outline_rounded
                    : Icons.info_outline_rounded,
                size: 15,
                color: _lastSyncedSettingsAt != null
                    ? AppConstants.posGreenDark
                    : AppConstants.posTextLight,
              ),
              const SizedBox(width: 7),
              Text(
                syncedAtLabel(),
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: _lastSyncedSettingsAt != null
                      ? AppConstants.posGreenDark
                      : AppConstants.posTextLight,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ],
      ),
      footer: Row(
        children: [
          Expanded(
            child: _syncSettingsFeedback == null
                ? Text(
                    'Synced automatically once when the Cash Register opens and stored locally across the app.',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: AppConstants.posTextLight,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  )
                : _feedbackMessage(_syncSettingsFeedback!),
          ),
          const SizedBox(width: 16),
          ElevatedButton.icon(
            onPressed: _isSyncingSettings ? null : _syncSettingsNow,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              foregroundColor: Colors.white,
              disabledBackgroundColor: const Color(0xFFE5E7EB),
              disabledForegroundColor: AppConstants.posTextLight,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            icon: _isSyncingSettings
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.sync_rounded, size: 16),
            label: Text(
              _isSyncingSettings ? 'Syncing...' : 'Sync Settings Now',
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  /// A compact status chip showing one sync-managed setting.
  Widget _syncChip({
    required IconData icon,
    required String label,
    required String value,
    required bool synced,
    bool liveData = false,
  }) {
    final Color bg;
    final Color fg;
    final Color border;
    if (liveData) {
      bg = const Color(0xFFEFF6FF);
      fg = const Color(0xFF1D4ED8);
      border = const Color(0xFFBFDBFE);
    } else if (synced) {
      bg = AppConstants.posGreenLight;
      fg = AppConstants.posGreenDark;
      border = AppConstants.posGreen.withValues(alpha: 0.25);
    } else {
      bg = const Color(0xFFF3F4F6);
      fg = AppConstants.posTextLight;
      border = const Color(0xFFE5E7EB);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: fg),
          const SizedBox(width: 7),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: fg.withValues(alpha: 0.7),
                  letterSpacing: 0.4,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              Text(
                value,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  CARD 1 — PRODUCT GRID LAYOUT
  // ══════════════════════════════════════════════════

  Widget _buildProductGridSettingsCard() {
    const columnOptions = [3, 4, 5, 6, 7];
    final isDineIn = BusinessModuleService.instance.isDineInEnabled();

    return _configCard(
      icon: Icons.grid_view_rounded,
      title: isDineIn
          ? 'Product, ODS & KDS Grid Layout Settings'
          : 'Product Grid Layout Settings',
      subtitle: isDineIn
          ? 'Customize product card display, ODS density, and KDS card grid & orientation.'
          : 'Customize product card display and grid columns.',
      child: _isLoadingGrid
          ? _cardLoader()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Toggle: Enable Product Images ──
                Text(
                  'Product Images Visibility',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 4),
                Text(
                  'Enable to display 1:1 square product images. Disable for a clean text-only card layout with maximum name and price visibility.',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    // [ ON ] Show Product Images
                    GestureDetector(
                      onTap: () => setState(() {
                        _draftShowProductImages = true;
                        _gridFeedback = null;
                      }),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                        decoration: BoxDecoration(
                          color: _draftShowProductImages ? AppConstants.posGreen : const Color(0xFFF3F4F6),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: _draftShowProductImages ? AppConstants.posGreen : const Color(0xFFE5E7EB),
                            width: 1.5,
                          ),
                          boxShadow: _draftShowProductImages
                              ? [BoxShadow(color: AppConstants.posGreen.withValues(alpha: 0.25), blurRadius: 6, offset: const Offset(0, 2))]
                              : [],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.image_rounded,
                              size: 16,
                              color: _draftShowProductImages ? Colors.white : AppConstants.posTextMedium,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Show Product Images',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: _draftShowProductImages ? FontWeight.w700 : FontWeight.w600,
                                color: _draftShowProductImages ? Colors.white : AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    // [ OFF ] Hide Product Images
                    GestureDetector(
                      onTap: () => setState(() {
                        _draftShowProductImages = false;
                        _gridFeedback = null;
                      }),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                        decoration: BoxDecoration(
                          color: !_draftShowProductImages ? const Color(0xFF374151) : const Color(0xFFF3F4F6),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: !_draftShowProductImages ? const Color(0xFF374151) : const Color(0xFFE5E7EB),
                            width: 1.5,
                          ),
                          boxShadow: !_draftShowProductImages
                              ? [BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 6, offset: const Offset(0, 2))]
                              : [],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.hide_image_rounded,
                              size: 16,
                              color: !_draftShowProductImages ? Colors.white : AppConstants.posTextMedium,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'Hide Product Images',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: !_draftShowProductImages ? FontWeight.w700 : FontWeight.w600,
                                color: !_draftShowProductImages ? Colors.white : AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                if (!kIsWeb && Platform.isWindows) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF9FAFB),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.folder_outlined, size: 18, color: AppConstants.posTextMedium),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Local images are cached in AppData for offline operation.',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final opened = await ImageSyncService.instance.openImagesFolder();
                            if (!opened && mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Could not open folder in Explorer')),
                              );
                            }
                          },
                          icon: const Icon(Icons.open_in_new_rounded, size: 14),
                          label: Text('Open Folder in Explorer', style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppConstants.posTextDark,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            side: const BorderSide(color: Color(0xFFD1D5DB)),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                const Divider(color: Color(0xFFF3F4F6), height: 1),
                const SizedBox(height: 18),
                // ── Products per Row (Columns) ──
                Text(
                  'Products Per Row (Max Columns)',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 4),
                Text(
                  'On tablet and desktop screens, the grid automatically fills up to this column density based on screen width.',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 12),
                if (_taxAllowed) ...[
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: _draftProductBasedTaxEnabled
                          ? const Color(0xFFF0FDF4)
                          : const Color(0xFFF9FAFB),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _draftProductBasedTaxEnabled
                            ? const Color(0xFF86EFAC)
                            : const Color(0xFFE5E7EB),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Product-Based Tax',
                                    style: GoogleFonts.inter(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _draftProductBasedTaxEnabled
                                        ? 'Enabled: Products with their own tax use their product-specific rate; other products fall back to ${_syncedActiveTaxGroup != null ? _syncedActiveTaxGroup!.name : 'Overall Tax'}.'
                                        : 'Disabled: All products use ${_syncedActiveTaxGroup != null ? '${_syncedActiveTaxGroup!.name} (Tax Group Only)' : 'Overall Tax Only'}.',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      color: AppConstants.posTextMedium,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ],
                              ),
                            ),
                            _buildPosSwitch(
                              value: _draftProductBasedTaxEnabled,
                              onChanged: (val) => setState(() {
                                _draftProductBasedTaxEnabled = val;
                                _taxFeedback = null;
                              }),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Active Mode: ${SettingsService.formatTaxModeLabel(SettingsService.deriveTaxMode(activeTaxGroup: _syncedActiveTaxGroup, productBasedTaxAllowed: _taxAllowed, productBasedTaxEnabled: _draftProductBasedTaxEnabled))}',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posGreenDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: columnOptions.map((cols) {
                    final isSelected = _draftGridColumns == cols;
                    return GestureDetector(
                      onTap: () => setState(() {
                        _draftGridColumns = cols;
                        _gridFeedback = null;
                      }),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(
                          color: isSelected ? AppConstants.posGreen : const Color(0xFFF3F4F6),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: isSelected ? AppConstants.posGreen : const Color(0xFFE5E7EB),
                            width: 1.5,
                          ),
                          boxShadow: isSelected
                              ? [BoxShadow(color: AppConstants.posGreen.withValues(alpha: 0.25), blurRadius: 6, offset: const Offset(0, 2))]
                              : [],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.grid_on_rounded,
                              size: 15,
                              color: isSelected ? Colors.white : AppConstants.posTextMedium,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '$cols per row',
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                                color: isSelected ? Colors.white : AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
                if (isDineIn) ...[
                  const SizedBox(height: 22),
                  const Divider(color: Color(0xFFF3F4F6), height: 1),
                  const SizedBox(height: 18),
                  // ── ODS Card Grid (Columns: 4, 5, 6) ──
                  Text(
                    'ODS Card Grid (Order Display System)',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Configure how many ticket cards appear per row in ODS Mode (Preparing and Ready columns). Persisted in SQLite.',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [4, 5, 6].map((cols) {
                      final isSelected = _draftOdsGridColumns == cols;
                      return GestureDetector(
                        onTap: () => setState(() {
                          _draftOdsGridColumns = cols;
                          _gridFeedback = null;
                        }),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          decoration: BoxDecoration(
                            color: isSelected ? const Color(0xFF6366F1) : const Color(0xFFF3F4F6),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isSelected ? const Color(0xFF6366F1) : const Color(0xFFE5E7EB),
                              width: 1.5,
                            ),
                            boxShadow: isSelected
                                ? [
                                    BoxShadow(
                                      color: const Color(0xFF6366F1).withValues(alpha: 0.25),
                                      blurRadius: 6,
                                      offset: const Offset(0, 2),
                                    )
                                  ]
                                : [],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.display_settings_rounded,
                                size: 15,
                                color: isSelected ? Colors.white : AppConstants.posTextMedium,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '$cols per row',
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                                  color: isSelected ? Colors.white : AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 22),
                  const Divider(color: Color(0xFFF3F4F6), height: 1),
                  const SizedBox(height: 18),
                  // ── KDS Card Grid (Columns: 1, 2, 3) ──
                  Text(
                    'KDS Card Grid (Kitchen Display System)',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Configure how many kitchen order cards appear per row in Kitchen Mode (KDS). Persisted in SQLite.',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [1, 2, 3].map((cols) {
                      final isSelected = _draftKdsGridColumns == cols;
                      return GestureDetector(
                        onTap: () => setState(() {
                          _draftKdsGridColumns = cols;
                          _gridFeedback = null;
                        }),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          decoration: BoxDecoration(
                            color: isSelected ? const Color(0xFFF59E0B) : const Color(0xFFF3F4F6),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isSelected ? const Color(0xFFF59E0B) : const Color(0xFFE5E7EB),
                              width: 1.5,
                            ),
                            boxShadow: isSelected
                                ? [
                                    BoxShadow(
                                      color: const Color(0xFFF59E0B).withValues(alpha: 0.25),
                                      blurRadius: 6,
                                      offset: const Offset(0, 2),
                                    )
                                  ]
                                : [],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.kitchen_rounded,
                                size: 15,
                                color: isSelected ? Colors.white : AppConstants.posTextMedium,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '$cols per row',
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                                  color: isSelected ? Colors.white : AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 22),
                  const Divider(color: Color(0xFFF3F4F6), height: 1),
                  const SizedBox(height: 18),
                  // ── KDS Orientation (Vertical / Horizontal) ──
                  Text(
                    'KDS Orientation',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Select vertical scrolling or horizontal swiping layout for Kitchen Mode (KDS).',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: [
                      _buildKdsOrientationOption(
                        label: 'Vertical',
                        icon: Icons.view_agenda_rounded,
                        isSelected: _draftKdsOrientation == 'Vertical',
                        onTap: () => setState(() {
                          _draftKdsOrientation = 'Vertical';
                          _gridFeedback = null;
                        }),
                      ),
                      _buildKdsOrientationOption(
                        label: 'Horizontal',
                        icon: Icons.view_column_rounded,
                        isSelected: _draftKdsOrientation == 'Horizontal',
                        onTap: () => setState(() {
                          _draftKdsOrientation = 'Horizontal';
                          _gridFeedback = null;
                        }),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 22),
                const Divider(color: Color(0xFFF3F4F6), height: 1),
                const SizedBox(height: 18),
                // ── KDS Recovery Passing Time Window (Minutes) ──
                Text(
                  'KDS Ticket Passing Time Window',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 4),
                Text(
                  'When switching Offline → Online, only send offline orders placed within the selected recent minutes to Kitchen Mode (KDS). Older orders remain saved in backend history as Closed.',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 12),
                if (_taxAllowed) ...[
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: _draftProductBasedTaxEnabled
                          ? const Color(0xFFF0FDF4)
                          : const Color(0xFFF9FAFB),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _draftProductBasedTaxEnabled
                            ? const Color(0xFF86EFAC)
                            : const Color(0xFFE5E7EB),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Product-Based Tax',
                                    style: GoogleFonts.inter(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _draftProductBasedTaxEnabled
                                        ? 'Enabled: Products with their own tax use their product-specific rate; other products fall back to ${_syncedActiveTaxGroup != null ? _syncedActiveTaxGroup!.name : 'Overall Tax'}.'
                                        : 'Disabled: All products use ${_syncedActiveTaxGroup != null ? '${_syncedActiveTaxGroup!.name} (Tax Group Only)' : 'Overall Tax Only'}.',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      color: AppConstants.posTextMedium,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ],
                              ),
                            ),
                            _buildPosSwitch(
                              value: _draftProductBasedTaxEnabled,
                              onChanged: (val) => setState(() {
                                _draftProductBasedTaxEnabled = val;
                                _taxFeedback = null;
                              }),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Active Mode: ${SettingsService.formatTaxModeLabel(SettingsService.deriveTaxMode(activeTaxGroup: _syncedActiveTaxGroup, productBasedTaxAllowed: _taxAllowed, productBasedTaxEnabled: _draftProductBasedTaxEnabled))}',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posGreenDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final entry in const [
                      (15, '15 Minutes'),
                      (30, '30 Minutes'),
                      (60, '60 Minutes'),
                      (0, 'All Orders'),
                    ])
                      ChoiceChip(
                        label: Text(entry.$2),
                        selected: _draftKdsSyncWindowMinutes == entry.$1,
                        selectedColor: const Color(0xFFF59E0B),
                        backgroundColor: const Color(0xFFF3F4F6),
                        labelStyle: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: _draftKdsSyncWindowMinutes == entry.$1
                              ? Colors.white
                              : AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        onSelected: (_) => setState(() {
                          _draftKdsSyncWindowMinutes = entry.$1;
                          _gridFeedback = null;
                        }),
                      ),
                  ],
                ),
                const SizedBox(height: 22),
                const Divider(color: Color(0xFFF3F4F6), height: 1),
                const SizedBox(height: 14),
                // ── Direct Close Ticket on Complete Order ──
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  activeColor: AppConstants.posGreen,
                  title: Text(
                    'Close Kitchen Ticket When Order Is Completed',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  subtitle: Text(
                    'Default: ON. Applies to Dine-In orders only — completing order payment automatically closes associated kitchen tickets in the background (both online and offline). Quick Sale is unaffected.',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  value: _draftDirectCloseTicket,
                  onChanged: (val) => setState(() {
                    _draftDirectCloseTicket = val;
                    _gridFeedback = null;
                  }),
                ),
              ],
            ),
      footer: _isLoadingGrid
          ? null
          : _cardFooter(
              isDirty: _isGridDirty,
              isSaving: _isSavingGrid,
              onSave: _saveGridSettings,
              feedback: _gridFeedback,
              label: 'Save Grid Layout',
            ),
    );
  }

  Widget _buildKdsOrientationOption({
    required String label,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFF59E0B) : const Color(0xFFF3F4F6),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? const Color(0xFFF59E0B) : const Color(0xFFE5E7EB),
            width: 1.5,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.25),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  )
                ]
              : [],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: isSelected ? Colors.white : AppConstants.posTextMedium,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                color: isSelected ? Colors.white : AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  CARD 1B — VIEW ORDERS SETTINGS
  // ══════════════════════════════════════════════════

  Widget _buildViewOrdersSettingsCard() {
    return _configCard(
      icon: Icons.layers_rounded,
      title: 'View Orders Settings',
      subtitle: 'Configure how Kitchen In, Kitchen In (T), and Smart Ordering screens appear in the sidebar navigation.',
      child: _isLoadingViewOrders
          ? _cardLoader()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Sidebar Order Screen Navigation',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 4),
                Text(
                  'Choose whether order screens are displayed as individual options in the sidebar or unified under a single "View Orders" screen with a common header.',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 16),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final isNarrow = constraints.maxWidth < 600;
                    final individualTile = _buildViewOrdersModeTile(
                      mode: SettingsService.kViewOrdersModeIndividual,
                      title: 'Individual View (Default)',
                      subtitle: 'Display Kitchen In, Kitchen In (T), and Smart Ordering as separate options in the sidebar.',
                      icon: Icons.view_sidebar_rounded,
                    );
                    final commonTile = _buildViewOrdersModeTile(
                      mode: SettingsService.kViewOrdersModeCommon,
                      title: 'Common View',
                      subtitle: 'Hide the three individual sidebar options and display a single View Orders option in the sidebar.',
                      icon: Icons.tab_rounded,
                    );

                    if (isNarrow) {
                      return Column(
                        children: [
                          individualTile,
                          const SizedBox(height: 12),
                          commonTile,
                        ],
                      );
                    }

                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: individualTile),
                        const SizedBox(width: 14),
                        Expanded(child: commonTile),
                      ],
                    );
                  },
                ),
              ],
            ),
      footer: _isLoadingViewOrders
          ? null
          : _cardFooter(
              isDirty: _isViewOrdersDirty,
              isSaving: _isSavingViewOrders,
              onSave: _saveViewOrdersSettings,
              feedback: _viewOrdersFeedback,
              label: 'Save View Orders Settings',
            ),
    );
  }

  Widget _buildViewOrdersModeTile({
    required String mode,
    required String title,
    required String subtitle,
    required IconData icon,
  }) {
    final isSelected = _draftViewOrdersMode == mode;
    return GestureDetector(
      onTap: () => setState(() {
        _draftViewOrdersMode = mode;
        _viewOrdersFeedback = null;
      }),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isSelected ? AppConstants.posGreenLight : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? AppConstants.posGreen : const Color(0xFFE5E7EB),
            width: isSelected ? 2 : 1.5,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: AppConstants.posGreen.withValues(alpha: 0.15),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : [],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: isSelected ? AppConstants.posGreen : const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    icon,
                    size: 20,
                    color: isSelected ? Colors.white : AppConstants.posTextMedium,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: isSelected ? AppConstants.posGreen : AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                if (isSelected)
                  const Icon(
                    Icons.check_circle_rounded,
                    color: AppConstants.posGreen,
                    size: 20,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              subtitle,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppConstants.posTextMedium,
                height: 1.4,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  CARD 1C — PRINT RECEIPT SETTINGS
  // ══════════════════════════════════════════════════

  Widget _buildPrintReceiptSettingsCard() {
    final effectiveDraftRole =
        _draftReceiptShowUserName && _draftReceiptShowUserRole;

    return _configCard(
      icon: Icons.receipt_long_rounded,
      title: 'Print Receipt Settings',
      subtitle:
          'Configure optional user, customer, and Product Report modifier display settings.',
      child: _isLoadingPrintReceipt
          ? _cardLoader()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildReceiptToggleTile(
                  switchKey: const Key('receipt_setting_user_name_switch'),
                  title: 'User Name',
                  subtitle: _draftReceiptShowUserName
                      ? 'Enabled · Prints the logged-in user name centered above receipt date & time.'
                      : 'Disabled · Logged-in user name and User Role are hidden on receipts.',
                  value: _draftReceiptShowUserName,
                  onChanged: (val) => setState(() {
                    _draftReceiptShowUserName = val;
                    if (!val) {
                      _draftReceiptShowUserRole = false;
                    }
                    _printReceiptFeedback = null;
                  }),
                ),
                const SizedBox(height: 12),
                _buildReceiptToggleTile(
                  switchKey: const Key('receipt_setting_user_role_switch'),
                  title: 'User Role',
                  subtitle: !_draftReceiptShowUserName
                      ? 'Automatically disabled while User Name is OFF.'
                      : (effectiveDraftRole
                          ? 'Enabled · Displays role beside user name (e.g. Santhosh (Admin)).'
                          : 'Disabled · Displays only the user name without role.'),
                  value: effectiveDraftRole,
                  enabled: _draftReceiptShowUserName,
                  onChanged: _draftReceiptShowUserName
                      ? (val) => setState(() {
                            _draftReceiptShowUserRole = val;
                            _printReceiptFeedback = null;
                          })
                      : null,
                ),
                const SizedBox(height: 12),
                _buildReceiptToggleTile(
                  switchKey: const Key('receipt_setting_customer_name_switch'),
                  title: 'Customer Name',
                  subtitle: _draftReceiptShowCustomerName
                      ? 'Enabled · Prints Customer Name & Phone line by line left-aligned below user details.'
                      : 'Disabled · Customer details are omitted from Order Receipts.',
                  value: _draftReceiptShowCustomerName,
                  onChanged: (val) => setState(() {
                    _draftReceiptShowCustomerName = val;
                    _printReceiptFeedback = null;
                  }),
                ),
                const SizedBox(height: 12),
                _buildReceiptToggleTile(
                  switchKey:
                      const Key('receipt_setting_product_with_modifier_switch'),
                  title: 'Product with Modifier',
                  subtitle: _draftReceiptShowProductWithModifier
                      ? 'Enabled · Product Report displays modifiers separately below each product with quantity sold and amount.'
                      : 'Disabled · Product Report displays products and modifiers together as a combined product entry.',
                  value: _draftReceiptShowProductWithModifier,
                  onChanged: (val) => setState(() {
                    _draftReceiptShowProductWithModifier = val;
                    _printReceiptFeedback = null;
                  }),
                ),
                const SizedBox(height: 16),
                const Divider(height: 1, color: Color(0xFFE5E7EB)),
                const SizedBox(height: 14),
                Text(
                  'Product Wise Tax Print',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 10),
                _buildReceiptToggleTile(
                  switchKey: const Key(
                    'receipt_setting_show_product_tax_in_summary_switch',
                  ),
                  title: 'Show Product Tax in Summary',
                  subtitle: _draftReceiptShowProductTaxInSummary
                      ? 'Enabled · Displays consolidated Product Based Tax as a single line in the receipt summary.'
                      : (_draftReceiptProductWiseTaxPrint
                          ? 'Active via Product-Wise Tax Print · Consolidated Product Based Tax will be shown in the summary.'
                          : 'Disabled · Maintains the standard receipt tax breakdown format.'),
                  value: _draftReceiptShowProductTaxInSummary,
                  onChanged: (val) => setState(() {
                    _draftReceiptShowProductTaxInSummary = val;
                    _printReceiptFeedback = null;
                  }),
                ),
                const SizedBox(height: 12),
                _buildReceiptToggleTile(
                  switchKey: const Key(
                    'receipt_setting_product_wise_tax_print_switch',
                  ),
                  title: 'Product-Wise Tax Print',
                  subtitle: _draftReceiptProductWiseTaxPrint
                      ? 'Enabled · Displays each product\'s applicable tax directly below the product and consolidated tax in the summary.'
                      : 'Disabled · Individual per-product tax lines are hidden on Order Receipts.',
                  value: _draftReceiptProductWiseTaxPrint,
                  onChanged: (val) => setState(() {
                    _draftReceiptProductWiseTaxPrint = val;
                    _printReceiptFeedback = null;
                  }),
                ),
                if (_draftReceiptShowUserName ||
                    _draftReceiptShowCustomerName) ...[
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Receipt Header Preview',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextMedium,
                            letterSpacing: 0.4,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 6),
                        if (_draftReceiptShowUserName)
                          Text(
                            effectiveDraftRole
                                ? 'Santhosh (Admin)'
                                : 'Santhosh',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.robotoMono(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                          ),
                        if (_draftReceiptShowCustomerName) ...[
                          if (_draftReceiptShowUserName)
                            const SizedBox(height: 4),
                          Text(
                            'Customer: Customer Name\nPhone: Customer Phone Number',
                            textAlign: TextAlign.left,
                            style: GoogleFonts.robotoMono(
                              fontSize: 11.5,
                              color: AppConstants.posTextDark,
                              height: 1.4,
                            ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
      footer: _isLoadingPrintReceipt
          ? null
          : _cardFooter(
              isDirty: _isPrintReceiptDirty,
              isSaving: _isSavingPrintReceipt,
              onSave: _savePrintReceiptSettings,
              feedback: _printReceiptFeedback,
              label: 'Save Print Receipt Settings',
            ),
    );
  }

  Widget _buildReceiptToggleTile({
    required Key switchKey,
    required String title,
    required String subtitle,
    required bool value,
    bool enabled = true,
    required ValueChanged<bool>? onChanged,
  }) {
    final activeHighlight = enabled && value;
    return Opacity(
      opacity: enabled ? 1.0 : 0.65,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: activeHighlight
              ? AppConstants.posGreen.withValues(alpha: 0.06)
              : const Color(0xFFF9FAFB),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: activeHighlight
                ? AppConstants.posGreen.withValues(alpha: 0.35)
                : const Color(0xFFE5E7EB),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            _buildPosSwitch(
              key: switchKey,
              value: value,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  CARD 3B — LABEL PRINTING SETTINGS
  // ══════════════════════════════════════════════════

  Widget _buildLabelPrintingSettingsCard() {
    return Container(
      key: const Key('label_printing_settings_card'),
      child: _configCard(
        icon: Icons.label_outline_rounded,
        title: 'Label Printing Settings',
        subtitle:
            'Configure thermal product label layout, modifier visibility, and independent modifier pricing.',
        child: _isLoadingLabelPrinting
            ? _cardLoader()
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildReceiptToggleTile(
                    switchKey: const Key('label_setting_show_modifiers_switch'),
                    title: 'Show Modifiers',
                    subtitle: _draftLabelShowModifiers
                        ? 'Enabled · Product modifiers print left-aligned below the centered product name (overflow continues onto CONT labels).'
                        : 'Disabled · Product modifiers are hidden on product labels.',
                    value: _draftLabelShowModifiers,
                    onChanged: (val) => setState(() {
                      _draftLabelShowModifiers = val;
                      _labelPrintingFeedback = null;
                    }),
                  ),
                  const SizedBox(height: 12),
                  _buildReceiptToggleTile(
                    switchKey:
                        const Key('label_setting_show_modifier_price_switch'),
                    title: 'Show Modifier Price',
                    subtitle: _draftLabelShowModifierPrice
                        ? 'Enabled · Modifier prices are printed alongside modifier names (independent of Show Modifiers).'
                        : 'Disabled · Modifier names are printed without prices.',
                    value: _draftLabelShowModifierPrice,
                    onChanged: (val) => setState(() {
                      _draftLabelShowModifierPrice = val;
                      _labelPrintingFeedback = null;
                    }),
                  ),
                ],
              ),
        footer: _isLoadingLabelPrinting
            ? null
            : _cardFooter(
                isDirty: _isLabelPrintingDirty,
                isSaving: _isSavingLabelPrinting,
                onSave: _saveLabelPrintingSettings,
                feedback: _labelPrintingFeedback,
                label: 'Save Label Printing Settings',
              ),
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  CARD 3C — BARCODE LABEL PRINTING SETTINGS
  // ══════════════════════════════════════════════════

  Widget _buildBarcodeLabelPrintingSettingsCard() {
    return Container(
      key: const Key('barcode_label_printing_settings_card'),
      child: _configCard(
        icon: Icons.qr_code_2_rounded,
        title: 'Barcode Label Printing Settings',
        subtitle:
            'Configure thermal barcode label layout and product price visibility without SKU or modifiers.',
        child: _isLoadingBarcodeLabelPrinting
            ? _cardLoader()
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildReceiptToggleTile(
                    switchKey:
                        const Key('barcode_label_setting_show_price_switch'),
                    title: 'Show Product Price',
                    subtitle: _draftBarcodeLabelShowPrice
                        ? 'Enabled · Prints the product price centered below the barcode.'
                        : 'Disabled · Barcode label shows only the product name and barcode.',
                    value: _draftBarcodeLabelShowPrice,
                    onChanged: (val) => setState(() {
                      _draftBarcodeLabelShowPrice = val;
                      _barcodeLabelPrintingFeedback = null;
                    }),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(
                          'Barcode Label Preview',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextMedium,
                            letterSpacing: 0.4,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Cold Coffee',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '||||| ||| |||| ||| |||||',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.robotoMono(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.5,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                        ),
                        if (_draftBarcodeLabelShowPrice) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Rs 150.00',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
        footer: _isLoadingBarcodeLabelPrinting
            ? null
            : _cardFooter(
                isDirty: _isBarcodeLabelPrintingDirty,
                isSaving: _isSavingBarcodeLabelPrinting,
                onSave: _saveBarcodeLabelPrintingSettings,
                feedback: _barcodeLabelPrintingFeedback,
                label: 'Save Barcode Label Printing Settings',
              ),
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  CARD 2 — FLOOR & TABLE MANAGEMENT
  // ══════════════════════════════════════════════════

  Widget _buildFloorAndTableManagementCard() {
    return _configCard(
      icon: Icons.table_restaurant_rounded,
      title: 'Floor & Table Management',
      subtitle: 'Configure dining floors and table layouts for your establishment.',
      headerAction: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            onPressed: _loadFloors,
            icon: const Icon(Icons.refresh_rounded, size: 20, color: Color(0xFF6B7280)),
            tooltip: 'Reload floors & tables',
          ),
          const SizedBox(width: 4),
          ElevatedButton.icon(
            onPressed: _exportTablesQrPdf,
            icon: const Icon(Icons.picture_as_pdf_rounded, size: 16, color: Colors.white),
            label: Text('Export Table', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0F766E),
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
          const SizedBox(width: 8),
          ElevatedButton.icon(
            onPressed: _openAddFloorDialog,
            icon: const Icon(Icons.add_rounded, size: 18, color: Colors.white),
            label: Text('Create Floor', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        ],
      ),
      child: _isLoadingFloors
          ? _cardLoader()
          : _floors.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No floors created yet. Click "Create Floor" above to add your first floor.',
                      style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Floor selector bar
                    Row(
                      children: [
                        Text(
                          'Floors:',
                          style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: _floors.map((floor) {
                                final isSelected = _selectedFloor?.id == floor.id;
                                return GestureDetector(
                                  onTap: () {
                                    setState(() => _selectedFloor = floor);
                                    _loadTablesForFloor(floor.id);
                                  },
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 180),
                                    margin: const EdgeInsets.only(right: 10),
                                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                                    decoration: BoxDecoration(
                                      color: isSelected ? AppConstants.posGreen : const Color(0xFFF3F4F6),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: isSelected ? AppConstants.posGreen : const Color(0xFFE5E7EB),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        Text(
                                          floor.name,
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                                            color: isSelected ? Colors.white : AppConstants.posTextDark,
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                        const SizedBox(width: 6),
                                        if (isSelected)
                                          Row(
                                            children: [
                                              GestureDetector(
                                                onTap: () => _openEditFloorDialog(floor),
                                                child: const Icon(Icons.edit_outlined, size: 15, color: Colors.white),
                                              ),
                                              const SizedBox(width: 4),
                                              GestureDetector(
                                                onTap: () => _confirmDeleteFloor(floor),
                                                child: const Icon(Icons.delete_outline_rounded, size: 15, color: Colors.white),
                                              ),
                                            ],
                                          ),
                                      ],
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),

                    // Tables for the selected floor
                    if (_selectedFloor != null) ...[
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Tables in "${_selectedFloor!.name}":',
                              style: GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                          ElevatedButton.icon(
                            onPressed: _openAddTableDialog,
                            icon: const Icon(Icons.add_rounded, size: 16, color: Colors.white),
                            label: Text('Create Table', style: GoogleFonts.inter(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppConstants.posGreen,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      _isLoadingTables
                          ? _cardLoader()
                          : _tables.isEmpty
                              ? Container(
                                  padding: const EdgeInsets.all(32),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF9FAFB),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: const Color(0xFFE5E7EB)),
                                  ),
                                  child: Center(
                                    child: Column(
                                      children: [
                                        const Icon(Icons.table_bar_outlined, size: 36, color: Color(0xFF9CA3AF)),
                                        const SizedBox(height: 8),
                                        Text(
                                          'No tables created for "${_selectedFloor!.name}" yet.',
                                          style: GoogleFonts.inter(color: AppConstants.posTextMedium, fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : LayoutBuilder(
                                  builder: (context, constraints) {
                                    final columns = constraints.maxWidth >= 600 ? 4 : 2;
                                    return GridView.builder(
                                      shrinkWrap: true,
                                      physics: const NeverScrollableScrollPhysics(),
                                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: columns,
                                        childAspectRatio: 1.35,
                                        crossAxisSpacing: 12,
                                        mainAxisSpacing: 12,
                                      ),
                                      itemCount: _tables.length,
                                      itemBuilder: (_, i) => _buildTableTile(_tables[i]),
                                    );
                                  },
                                ),
                    ],
                  ],
                ),
      footer: _isLoadingFloors || _floorFeedback == null
          ? null
          : _feedbackMessage(_floorFeedback!),
    );
  }

  Widget _buildTableTile(TableModel table) {
    final isSmartOrdering = BusinessModuleService.instance.isSmartOrderingEnabled();
    final showStaticTableQr = isSmartOrdering && _qrOrderType == SettingsService.kQrOrderTypeStatic;
    return Material(
      color: table.isAvailable ? const Color(0xFFECFDF5) : const Color(0xFFFFF7ED),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: showStaticTableQr ? () => _openTableQRDialog(table) : null,
        borderRadius: BorderRadius.circular(12),
        hoverColor: (table.isAvailable ? const Color(0xFF10B981) : const Color(0xFFF97316)).withValues(alpha: 0.08),
        splashColor: (table.isAvailable ? const Color(0xFF10B981) : const Color(0xFFF97316)).withValues(alpha: 0.16),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: table.isAvailable ? const Color(0xFF10B981) : const Color(0xFFF97316),
              width: 1.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: showStaticTableQr
                          ? 'Click to open Table – Smart Ordering'
                          : table.tableName,
                      child: Text(
                        table.tableName,
                        style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 14, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  if (showStaticTableQr) ...[
                    const SizedBox(width: 4),
                    Tooltip(
                      message: 'View & Print QR Code',
                      child: InkWell(
                        onTap: () => _openTableQRDialog(table),
                        borderRadius: BorderRadius.circular(6),
                        child: const Padding(
                          padding: EdgeInsets.all(3),
                          child: Icon(Icons.qr_code_2_rounded, size: 22, color: AppConstants.posGreenDark),
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 4),
                  Tooltip(
                    message: 'Edit Table',
                    child: InkWell(
                      onTap: () => _openEditTableDialog(table),
                      borderRadius: BorderRadius.circular(6),
                      child: const Padding(
                        padding: EdgeInsets.all(3),
                        child: Icon(Icons.edit_outlined, size: 21, color: Color(0xFF4B5563)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Tooltip(
                    message: 'Delete Table',
                    child: InkWell(
                      onTap: () => _confirmDeleteTable(table),
                      borderRadius: BorderRadius.circular(6),
                      child: const Padding(
                        padding: EdgeInsets.all(3),
                        child: Icon(Icons.delete_outline_rounded, size: 21, color: AppConstants.posRed),
                      ),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: table.isAvailable ? AppConstants.posGreen : const Color(0xFFF97316),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        table.status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '#${table.id}',
                    style: GoogleFonts.robotoMono(fontSize: 10, fontWeight: FontWeight.w600, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  CARD — FLOOR PLAN MANAGEMENT & VISUAL PREVIEW
  // ══════════════════════════════════════════════════

  Future<void> _updateFloorPlan() async {
    setState(() {
      _isUpdatingFloorPlan = true;
      _fpFeedback = null;
    });

    try {
      final ok = await FloorPlanState.instance.refresh();
      if (!mounted) return;

      if (ok) {
        final loadedFloors = FloorPlanState.instance.floors;
        final loadedTables = FloorPlanState.instance.tables;
        setState(() {
          _floors = loadedFloors;
          _tables = loadedTables;
          _floorPlanLastUpdatedAt = FloorPlanState.instance.lastSyncedAt ?? DateTime.now();
          _isUpdatingFloorPlan = false;
          _fpFeedback = const _CardFeedback(
            'Floor plan layout updated successfully from server and stored in application memory.',
            isError: false,
          );
          if (_selectedFpFloor == null && loadedFloors.isNotEmpty) {
            _selectedFpFloor = loadedFloors.first;
          } else if (_selectedFpFloor != null) {
            _selectedFpFloor = loadedFloors.firstWhere(
              (f) => f.id == _selectedFpFloor!.id,
              orElse: () => loadedFloors.first,
            );
          }
        });
      } else {
        setState(() {
          _isUpdatingFloorPlan = false;
          _fpFeedback = null;
        });
        await showApiErrorPopupFromResult(
          context,
          FloorPlanState.instance.lastErrorResult,
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isUpdatingFloorPlan = false;
        _fpFeedback = null;
      });
      await showApiErrorPopupFromResult(context, ApiErrorHelper.fromException(e));
    }
  }

  Future<void> _openFloorPlanEditor() async {
    final floorId = _selectedFpFloor?.id ?? (_floors.isNotEmpty ? _floors.first.id : null);
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (ctx) => FloorPlanEditorScreen(initialFloorId: floorId),
      ),
    );

    if (result == true && mounted) {
      await _updateFloorPlan();
    }
  }

  Widget _buildFloorPlanSettingsCard() {
    final currentFloor = _selectedFpFloor ?? (_floors.isNotEmpty ? _floors.first : null);
    final inMemoryTables = currentFloor != null
        ? FloorPlanState.instance.tablesForFloor(currentFloor.id)
        : <TableModel>[];
    final tables = inMemoryTables.isNotEmpty
        ? inMemoryTables
        : (currentFloor != null ? _tables.where((t) => t.floorId == currentFloor.id).toList() : <TableModel>[]);

    String lastUpdatedText() {
      if (_floorPlanLastUpdatedAt == null) return 'Stored in Memory';
      final dt = _floorPlanLastUpdatedAt!.toLocal();
      final h = dt.hour.toString().padLeft(2, '0');
      final m = dt.minute.toString().padLeft(2, '0');
      final s = dt.second.toString().padLeft(2, '0');
      return 'Last updated: $h:$m:$s';
    }

    return _configCard(
      icon: Icons.architecture_rounded,
      title: 'Floor Plan Management',
      subtitle:
          'Synchronize and manage the restaurant visual floor plan layout in application memory.',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Options: 1. Stored in Memory (text), 2. Edit Floor Plan (button), 3. Update Floor Plan (button)
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // 1. Stored in Memory -> text
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFCBD5E1)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.memory_rounded, size: 16, color: Color(0xFF475569)),
                    const SizedBox(width: 8),
                    Text(
                      _floorPlanLastUpdatedAt == null
                          ? 'Stored in Memory'
                          : 'Stored in Memory • ${lastUpdatedText()}',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF334155),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),

              // 2. Edit Floor Plan -> Button
              ElevatedButton.icon(
                onPressed: _openFloorPlanEditor,
                icon: const Icon(Icons.architecture_rounded, size: 16, color: Colors.white),
                label: Text(
                  'Edit Floor Plan',
                  style: GoogleFonts.inter(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0284C7),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),

              // 3. Update Floor Plan -> Button
              ElevatedButton.icon(
                onPressed: _isUpdatingFloorPlan ? null : _updateFloorPlan,
                icon: _isUpdatingFloorPlan
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      )
                    : const Icon(Icons.sync_rounded, size: 16, color: Colors.white),
                label: Text(
                  _isUpdatingFloorPlan ? 'Updating...' : 'Update Floor Plan',
                  style: GoogleFonts.inter(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Guidance banner
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFBBF7D0)),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline_rounded, size: 18, color: Color(0xFF16A34A)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Table positions and shapes configured in Admin Panel are stored in memory. Clicking "Update Floor Plan" downloads the latest layout. The Dine-In screen displays this layout with zero network requests.',
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: const Color(0xFF166534),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Floor selector tabs
          if (_floors.isNotEmpty) ...[
            Row(
              children: [
                Text(
                  'Select Floor Preview:',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: _floors.map((f) {
                        final isSelected = currentFloor?.id == f.id;
                        final count = FloorPlanState.instance.tablesForFloor(f.id).length;
                        final displayCount = count > 0 ? count : _tables.where((t) => t.floorId == f.id).length;
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: InkWell(
                            onTap: () => setState(() => _selectedFpFloor = f),
                            borderRadius: BorderRadius.circular(20),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                              decoration: BoxDecoration(
                                color: isSelected ? AppConstants.posGreen : Colors.white,
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: isSelected ? AppConstants.posGreen : AppConstants.posBorderMedium,
                                ),
                              ),
                              child: Text(
                                '${f.name} ($displayCount)',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: isSelected ? Colors.white : AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],

          // Visual Floor Plan preview workspace
          _buildFloorPlanPreviewWorkspace(currentFloor, tables),
        ],
      ),
      footer: _fpFeedback != null ? _feedbackMessage(_fpFeedback!) : null,
    );
  }

  Widget _buildFloorPlanPreviewWorkspace(FloorModel? floor, List<TableModel> tables) {
    if (floor == null) {
      return Container(
        height: 200,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppConstants.posBorderMedium),
        ),
        child: Text(
          'No floors available. Create a floor in the Floor & Table Management card first.',
          style: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      );
    }

    if (tables.isEmpty) {
      return Container(
        height: 240,
        width: double.infinity,
        padding: const EdgeInsets.all(24),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppConstants.posBorderMedium),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.table_restaurant_outlined, size: 42, color: Color(0xFF94A3B8)),
            const SizedBox(height: 12),
            Text(
              'No tables found for ${floor.name}',
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 6),
            Text(
              'Click "Update Floor Plan" above to fetch tables configured in the Admin Panel.',
              style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      );
    }

    final double canvasWidth = floor.canvasWidth > 0 ? floor.canvasWidth.toDouble() : 1200.0;
    final double canvasHeight = floor.canvasHeight > 0 ? floor.canvasHeight.toDouble() : 800.0;

    // Build the inner table stack
    Widget buildTableStack(double effectiveWidth, double effectiveHeight) {
      return Container(
        width: effectiveWidth,
        height: effectiveHeight,
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: const Color(0xFFCBD5E1), width: 2),
          borderRadius: BorderRadius.circular(8),
          boxShadow: const [
            BoxShadow(
              color: Color(0x0F000000),
              blurRadius: 16,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Stack(
          children: [
            // Background grid
            Positioned.fill(
              child: CustomPaint(
                painter: _GridBackgroundPainter(),
              ),
            ),
            // Tables
            for (var i = 0; i < tables.length; i++)
              () {
                final table = tables[i];
                final allAtZero = tables.length > 1 &&
                    tables.every((t) => t.positionX == 0.0 && t.positionY == 0.0);
                double left = table.positionX;
                double top = table.positionY;
                if (allAtZero || (left == 0.0 && top == 0.0 && i > 0)) {
                  final col = i % 5;
                  final row = i ~/ 5;
                  final w = table.width > 0 ? table.width : (table.shape.toLowerCase() == 'rectangle' ? 140.0 : 100.0);
                  final h = table.height > 0 ? table.height : (table.shape.toLowerCase() == 'rectangle' ? 90.0 : 100.0);
                  left = 40.0 + col * (w + 30.0);
                  top = 40.0 + row * (h + 30.0);
                }
                return Positioned(
                  left: left,
                  top: top,
                  width: table.width,
                  height: table.height,
                  child: _buildVisualTableWidget(table),
                );
              }(),
          ],
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Canvas header info
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: Row(
              children: [
                Text(
                  '${floor.name} (${tables.length} tables)',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const Spacer(),
                const Icon(
                  Icons.lock_outline_rounded,
                  size: 16,
                  color: Color(0xFF64748B),
                ),
                const SizedBox(width: 4),
                Text(
                  'Fixed Canvas: Scroll vertically and horizontally to view full floor plan',
                  style: GoogleFonts.inter(fontSize: 11.5, color: const Color(0xFF64748B)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),

          // Viewport — Fixed Mode
          SizedBox(
            height: 520,
            width: double.infinity,
            child: ClipRect(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final maxRight = tables.fold<double>(0.0, (prev, t) {
                    final tRight = t.positionX + t.width;
                    return tRight > prev ? tRight : prev;
                  });
                  final maxBottom = tables.fold<double>(0.0, (prev, t) {
                    final tBottom = t.positionY + t.height;
                    return tBottom > prev ? tBottom : prev;
                  });
                  final double effectiveWidth = math.max(canvasWidth, maxRight + 80.0);
                  final double effectiveHeight = math.max(canvasHeight, maxBottom + 80.0);
                  return _FixedModeFloorPlanViewport(
                    child: buildTableStack(effectiveWidth, effectiveHeight),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVisualTableWidget(TableModel table) {
    final bool isCircle = table.shape.toLowerCase() == 'circle';
    final Color statusColor = table.hasActiveOrder
        ? const Color(0xFFF97316)
        : (table.status == 'Reserved'
            ? const Color(0xFF64748B)
            : AppConstants.posGreen);

    final Color statusBg = table.hasActiveOrder
        ? const Color(0xFFFFF7ED)
        : (table.status == 'Reserved'
            ? const Color(0xFFF8FAFC)
            : const Color(0xFFF0FDF4));

    final isSmartOrdering = BusinessModuleService.instance.isSmartOrderingEnabled();
    final showStaticTableQr = isSmartOrdering && _qrOrderType == SettingsService.kQrOrderTypeStatic;
    return Material(
      color: Colors.transparent,
      shape: isCircle ? const CircleBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        onTap: showStaticTableQr ? () => _openTableQRDialog(table) : null,
        customBorder: isCircle ? const CircleBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        hoverColor: statusColor.withValues(alpha: 0.1),
        splashColor: statusColor.withValues(alpha: 0.2),
        child: Tooltip(
          message: showStaticTableQr
              ? 'Click to open Table – Smart Ordering'
              : table.tableName,
          child: Container(
            decoration: BoxDecoration(
              color: statusBg,
              shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
              borderRadius: isCircle ? null : BorderRadius.circular(12),
              border: Border.all(color: statusColor, width: 2),
              boxShadow: [
                BoxShadow(
                  color: statusColor.withValues(alpha: 0.15),
                  blurRadius: 6,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  table.tableName,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  CARD 4 — SMART ORDERING & CUSTOMER SETTINGS
  // ══════════════════════════════════════════════════

  Widget _buildSmartOrderingCard() {
    return _configCard(
      icon: Icons.qr_code_scanner_rounded,
      title: 'Smart Ordering & Customer Settings',
      subtitle: 'Configure customer registration password requirements and Smart Ordering web URL.',
      child: _isLoadingSmartOrdering
          ? _cardLoader()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Register with Password',
                              style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _draftRegisterWithPassword
                                  ? 'Enabled: Customer registration requires Name, Phone Number, and Password. Login requires Phone & Password.'
                                  : 'Disabled: Customer registration requires Name & Phone Number only. Login requires Phone Number.',
                              style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      _buildPosSwitch(
                        value: _draftRegisterWithPassword,
                        onChanged: (val) => setState(() {
                          _draftRegisterWithPassword = val;
                          _smartOrderingFeedback = null;
                        }),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Show Print QR Icon in Cart',
                              style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _draftShowPrintQrInCart
                                  ? 'Enabled: Display the Print QR icon in Dine-In and Quick Sale Cart headers.'
                                  : 'Disabled: Hide the Print QR icon from Dine-In and Quick Sale Cart headers.',
                              style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      _buildPosSwitch(
                        value: _draftShowPrintQrInCart,
                        onChanged: (val) => setState(() {
                          _draftShowPrintQrInCart = val;
                          _smartOrderingFeedback = null;
                        }),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'Smart Ordering App Web Base URL',
                  style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: TextFormField(
                    controller: _smartOrderingUrlCtrl,
                    style: GoogleFonts.inter(fontSize: 13.5, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    onChanged: (_) => setState(() => _smartOrderingFeedback = null),
                    decoration: InputDecoration(
                      hintText: 'e.g. https://smart-ordering.iqpos.in',
                      filled: true,
                      fillColor: const Color(0xFFF9FAFB),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppConstants.posBorderMedium),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppConstants.posBorderMedium),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppConstants.posGreen, width: 1.5),
                      ),
                    ),
                  ),
                ),
              ],
            ),
      footer: _isLoadingSmartOrdering
          ? null
          : _cardFooter(
              isDirty: _isSmartOrderingDirty,
              isSaving: _isSavingSmartOrdering,
              onSave: _saveSmartOrderingSettings,
              feedback: _smartOrderingFeedback,
              label: 'Save Smart Ordering Settings',
            ),
    );
  }

  // ══════════════════════════════════════════════════
  //  CARD 3 — TAX PERCENTAGE
  // ══════════════════════════════════════════════════

  Widget _buildTaxSettingsCard() {
    return _configCard(
      icon: Icons.percent_rounded,
      title: 'Tax Percentage Settings',
      subtitle:
          'Fallback default tax percentage applied when no Active Tax Group is selected in Business Settings.',
      child: _isLoadingTax
          ? _cardLoader()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_syncedActiveTaxGroup != null) ...[
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 14),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppConstants.posGreen.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.check_circle_rounded,
                          size: 18,
                          color: AppConstants.posGreenDark,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Active Cart Tax Group: ${_syncedActiveTaxGroup!.name} (${formatTaxPercentLabel(_syncedActiveTaxGroup!.totalPercentage)}% · ${_syncedActiveTaxGroup!.taxes.map((t) => '${t.name} ${formatTaxPercentLabel(t.percentage)}%').join(' + ')})',
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posGreenDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (_taxAllowed) ...[
                  Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: _draftProductBasedTaxEnabled
                          ? const Color(0xFFF0FDF4)
                          : const Color(0xFFF9FAFB),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: _draftProductBasedTaxEnabled
                            ? const Color(0xFF86EFAC)
                            : const Color(0xFFE5E7EB),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Product-Based Tax',
                                    style: GoogleFonts.inter(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    _draftProductBasedTaxEnabled
                                        ? 'Enabled: Products with their own tax use their product-specific rate; other products fall back to ${_syncedActiveTaxGroup != null ? _syncedActiveTaxGroup!.name : 'Overall Tax'}.'
                                        : 'Disabled: All products use ${_syncedActiveTaxGroup != null ? '${_syncedActiveTaxGroup!.name} (Tax Group Only)' : 'Overall Tax Only'}.',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      color: AppConstants.posTextMedium,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ],
                              ),
                            ),
                            _buildPosSwitch(
                              value: _draftProductBasedTaxEnabled,
                              onChanged: (val) => setState(() {
                                _draftProductBasedTaxEnabled = val;
                                _taxFeedback = null;
                              }),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Active Mode: ${SettingsService.formatTaxModeLabel(SettingsService.deriveTaxMode(activeTaxGroup: _syncedActiveTaxGroup, productBasedTaxAllowed: _taxAllowed, productBasedTaxEnabled: _draftProductBasedTaxEnabled))}',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posGreenDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _taxPresetChip(0.0, '0% (No Tax)'),
                    _taxPresetChip(5.0, '5% Standard'),
                    _taxPresetChip(7.0, '7% Reduced'),
                    _taxPresetChip(9.0, '9% High'),
                  ],
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: 200,
                  child: TextFormField(
                    controller: _taxCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    // Keeps the Save button's enabled state in step with typing.
                    onChanged: (_) => setState(() => _taxFeedback = null),
                    decoration: InputDecoration(
                      labelText: 'Custom rate',
                      labelStyle: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      floatingLabelStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600, color: AppConstants.posGreenDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      suffixText: '%',
                      suffixStyle: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      filled: true,
                      fillColor: const Color(0xFFF9FAFB),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppConstants.posBorderMedium),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppConstants.posBorderMedium),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: const BorderSide(color: AppConstants.posGreen, width: 1.5),
                      ),
                    ),
                  ),
                ),
              ],
            ),
      footer: _isLoadingTax
          ? null
          : _cardFooter(
              isDirty: _isTaxDirty,
              isSaving: _isSavingTax,
              onSave: _saveTaxSettings,
              feedback: _taxFeedback,
              label: 'Save Tax Rate',
            ),
    );
  }

  Widget _taxPresetChip(double val, String label) {
    // Reflects the pending draft, not the persisted value — nothing is written
    // until Save is pressed.
    final draft = _draftTax;
    final isSelected = draft != null && (draft - val).abs() < 0.01;

    return GestureDetector(
      onTap: () => setState(() {
        _taxCtrl.text = val.toStringAsFixed(1);
        _taxFeedback = null;
      }),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? AppConstants.posGreen : const Color(0xFFF3F4F6),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? AppConstants.posGreen : const Color(0xFFE5E7EB),
          ),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            color: isSelected ? Colors.white : AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  CARD 5 — EMAIL CONFIGURATION
  // ══════════════════════════════════════════════════

  Future<void> _loadEmailSettings() async {
    final email = await ReportEmailService.instance.getRecipientEmail() ?? '';
    final enabled = await ReportEmailService.instance.isSendEmailEnabled();
    if (!mounted) return;
    setState(() {
      _savedReportRecipientEmail = email;
      _reportEmailCtrl.text = email;
      _savedEnableSendEmail = enabled;
      _draftEnableSendEmail = enabled;
    });
  }

  Future<void> _saveEmailSettings() async {
    final input = _reportEmailCtrl.text.trim();
    if (input.isNotEmpty) {
      final emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
      if (!emailRegex.hasMatch(input)) {
        setState(() {
          _emailFeedback = const _CardFeedback('Please enter a valid email address.', isError: true);
        });
        return;
      }
    }

    setState(() {
      _isSavingEmailSettings = true;
      _emailFeedback = null;
    });

    final okEmail = await ReportEmailService.instance.saveRecipientEmail(input);
    final okToggle = await ReportEmailService.instance.setSendEmailEnabled(_draftEnableSendEmail);

    if (!mounted) return;
    setState(() {
      _isSavingEmailSettings = false;
      if (okEmail && okToggle) {
        _savedReportRecipientEmail = input;
        _savedEnableSendEmail = _draftEnableSendEmail;
        _emailFeedback = const _CardFeedback('Email configuration saved successfully.');
      } else {
        _emailFeedback = const _CardFeedback('Could not save email configuration.', isError: true);
      }
    });
  }

  Widget _buildEmailSettingsCard() {
    final isDirty = _draftEnableSendEmail != _savedEnableSendEmail ||
        _reportEmailCtrl.text.trim() != _savedReportRecipientEmail;

    return _configCard(
      icon: Icons.mark_email_read_outlined,
      title: 'Email Configuration',
      subtitle: 'Configure automated email sending and destination recipient email for PDF reports.',
      footer: _cardFooter(
        isDirty: isDirty,
        isSaving: _isSavingEmailSettings,
        onSave: _saveEmailSettings,
        feedback: _emailFeedback,
        label: 'Save',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // ── Enable/Disable Send Email Toggle ──
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: _draftEnableSendEmail
                  ? AppConstants.posGreen.withValues(alpha: 0.06)
                  : const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _draftEnableSendEmail
                    ? AppConstants.posGreen.withValues(alpha: 0.3)
                    : AppConstants.posBorderMedium,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(
                        _draftEnableSendEmail
                            ? Icons.check_circle_rounded
                            : Icons.remove_circle_outline_rounded,
                        size: 20,
                        color: _draftEnableSendEmail
                            ? AppConstants.posGreenDark
                            : AppConstants.posTextLight,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Enable Send Email',
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            Text(
                              _draftEnableSendEmail
                                  ? 'Active · Send Email buttons are enabled in Order Receipts and Analytics'
                                  : 'Disabled · Send Email buttons and options are hidden across the app',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                _buildPosSwitch(
                  value: _draftEnableSendEmail,
                  onChanged: (val) {
                    setState(() {
                      _draftEnableSendEmail = val;
                      _emailFeedback = null;
                    });
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          Text(
            'Report Email',
            style: GoogleFonts.inter(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: TextFormField(
              controller: _reportEmailCtrl,
              keyboardType: TextInputType.emailAddress,
              cursorColor: AppConstants.posGreen,
              onChanged: (_) => setState(() {
                _emailFeedback = null;
              }),
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              decoration: InputDecoration(
                filled: true,
                fillColor: Colors.white,
                hintText: 'e.g. manager@restaurant.com',
                hintStyle: GoogleFonts.inter(fontSize: 14, color: const Color(0xFF9CA3AF)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                prefixIcon: const Icon(Icons.email_outlined, color: Color(0xFF6B7280), size: 20),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: AppConstants.posGreen, width: 1.5),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'This email address is the destination for the reports generated and sent from the POS.',
            style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════
  //  OFFLINE MODE SETTINGS CARD
  // ══════════════════════════════════════════════════

  Future<void> _loadOfflineModeSettings() async {
    setState(() => _isLoadingOfflineMode = true);
    final enabled = await SettingsService.instance.getAutoSwitchOnlineEnabled();
    final interval =
        await SettingsService.instance.getAutoSwitchOnlineIntervalSeconds();
    final isPreset = SettingsService.presetAutoSwitchOnlineIntervalsSeconds
        .contains(interval);
    final customMins = (interval / 60).round().clamp(
          SettingsService.minCustomAutoSwitchOnlineMinutes,
          SettingsService.maxCustomAutoSwitchOnlineMinutes,
        );
    if (!mounted) return;
    setState(() {
      _savedAutoSwitchOnline = enabled;
      _draftAutoSwitchOnline = enabled;
      _savedAutoSwitchIntervalSeconds = interval;
      _draftAutoSwitchIntervalSeconds = interval;
      _savedAutoSwitchIsCustom = !isPreset;
      _draftAutoSwitchIsCustom = !isPreset;
      _autoSwitchIntervalCtrl.text = isPreset ? '1' : '$customMins';
      _isLoadingOfflineMode = false;
    });
  }

  Future<void> _saveOfflineModeSettings() async {
    final enabled = _draftAutoSwitchOnline;
    int interval = _savedAutoSwitchIntervalSeconds;
    bool isCustom = _draftAutoSwitchIsCustom;

    if (enabled) {
      if (isCustom) {
        final raw = _autoSwitchIntervalCtrl.text.trim();
        final parsedMins = int.tryParse(raw);
        if (parsedMins == null ||
            parsedMins < SettingsService.minCustomAutoSwitchOnlineMinutes ||
            parsedMins > SettingsService.maxCustomAutoSwitchOnlineMinutes) {
          setState(() {
            _offlineModeFeedback = const _CardFeedback(
              'Enter a valid custom interval between 1 and 60 minutes.',
              isError: true,
            );
          });
          return;
        }
        interval = parsedMins * 60;
      } else {
        interval = SettingsService.presetAutoSwitchOnlineIntervalsSeconds
                .contains(_draftAutoSwitchIntervalSeconds)
            ? _draftAutoSwitchIntervalSeconds
            : SettingsService.defaultAutoSwitchOnlineIntervalSeconds;
      }
    }

    setState(() {
      _isSavingOfflineMode = true;
      _offlineModeFeedback = null;
    });

    await SettingsService.instance.setAutoSwitchOnlineEnabled(enabled);
    if (enabled) {
      await SettingsService.instance
          .setAutoSwitchOnlineIntervalSeconds(interval);
    }
    OfflineSyncService.instance.applyAutoSwitchConfig(
      enabled: enabled,
      intervalSeconds: interval,
    );

    if (!mounted) return;
    final savedIsPreset = SettingsService
        .presetAutoSwitchOnlineIntervalsSeconds
        .contains(interval);
    setState(() {
      _isSavingOfflineMode = false;
      _savedAutoSwitchOnline = enabled;
      _savedAutoSwitchIntervalSeconds = interval;
      _draftAutoSwitchIntervalSeconds = interval;
      _savedAutoSwitchIsCustom = !savedIsPreset;
      _draftAutoSwitchIsCustom = !savedIsPreset;
      if (!savedIsPreset) {
        _autoSwitchIntervalCtrl.text = '${(interval / 60).round()}';
      }
      _offlineModeFeedback = _CardFeedback(
        enabled
            ? 'Offline Mode settings saved — Automatic Switch to Online Mode enabled (checks every ${_formatAutoSwitchInterval(interval)}).'
            : 'Offline Mode settings saved — Automatic Switch to Online Mode is OFF (manual switching only).',
      );
    });
  }

  /// Shared clean POS toggle switch used across all Settings & Configuration
  /// sections to avoid Material 3 dark/black track outlines or hover backgrounds.
  Widget _buildPosSwitch({
    Key? key,
    required bool value,
    ValueChanged<bool>? onChanged,
  }) {
    return Switch(
      key: key,
      value: value,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      splashRadius: 18,
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return Colors.white.withValues(alpha: 0.9);
        }
        return Colors.white;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return const Color(0xFFE2E8F0);
        }
        if (states.contains(WidgetState.selected)) {
          return AppConstants.posGreen;
        }
        return const Color(0xFFCBD5E1);
      }),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.pressed) ||
            states.contains(WidgetState.hovered)) {
          return states.contains(WidgetState.selected)
              ? AppConstants.posGreen.withValues(alpha: 0.12)
              : const Color(0xFF64748B).withValues(alpha: 0.10);
        }
        return Colors.transparent;
      }),
      onChanged: onChanged,
    );
  }

  Widget _buildAutoCheckIntervalOption({
    required Key key,
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? AppConstants.posGreen : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? AppConstants.posGreen
                  : const Color(0xFFD1D5DB),
              width: selected ? 1.4 : 1.0,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: AppConstants.posGreen.withValues(alpha: 0.22),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : const [
                    BoxShadow(
                      color: Color(0x06000000),
                      blurRadius: 3,
                      offset: Offset(0, 1),
                    ),
                  ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 15,
                color: selected ? Colors.white : const Color(0xFF64748B),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStepperIconButton({
    required Key key,
    required IconData icon,
    required VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    return Material(
      color: enabled ? Colors.white : const Color(0xFFF3F4F6),
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: enabled
                  ? const Color(0xFFD1D5DB)
                  : const Color(0xFFE5E7EB),
            ),
          ),
          child: Icon(
            icon,
            size: 18,
            color: enabled
                ? AppConstants.posTextDark
                : const Color(0xFF9CA3AF),
          ),
        ),
      ),
    );
  }

  Widget _buildOfflineModeSettingsCard() {
    final currentCustomMins =
        (int.tryParse(_autoSwitchIntervalCtrl.text.trim()) ??
                (_draftAutoSwitchIntervalSeconds / 60).round())
            .clamp(
      SettingsService.minCustomAutoSwitchOnlineMinutes,
      SettingsService.maxCustomAutoSwitchOnlineMinutes,
    );

    void updateCustomMinutes(int mins) {
      final clamped = mins.clamp(
        SettingsService.minCustomAutoSwitchOnlineMinutes,
        SettingsService.maxCustomAutoSwitchOnlineMinutes,
      );
      setState(() {
        _autoSwitchIntervalCtrl.text = '$clamped';
        _draftAutoSwitchIntervalSeconds = clamped * 60;
        _offlineModeFeedback = null;
      });
    }

    return _configCard(
      icon: Icons.cloud_sync_rounded,
      title: 'Offline Mode Settings',
      subtitle:
          'Control whether the POS automatically checks connectivity and switches back to Online Mode.',
      child: _isLoadingOfflineMode
          ? _cardLoader()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: _draftAutoSwitchOnline
                        ? const Color(0xFFF0FDF4)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _draftAutoSwitchOnline
                          ? const Color(0xFF86EFAC)
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: _draftAutoSwitchOnline
                              ? AppConstants.posGreenLight
                              : const Color(0xFFE2E8F0),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          _draftAutoSwitchOnline
                              ? Icons.wifi_protected_setup_rounded
                              : Icons.cloud_off_rounded,
                          size: 20,
                          color: _draftAutoSwitchOnline
                              ? AppConstants.posGreenDark
                              : const Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Automatic Switch to Online Mode',
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _draftAutoSwitchOnline
                                  ? 'Enabled: While in Offline Mode, the POS periodically checks server reachability, automatically syncs queued offline orders in safe batches, and switches back to Online Mode.'
                                  : 'Disabled: Automatic Online switching and background connectivity checks are completely turned off. Use the header switch to return to Online Mode manually.',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppConstants.posTextMedium,
                                height: 1.4,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      _buildPosSwitch(
                        key: const ValueKey('auto_switch_online_toggle'),
                        value: _draftAutoSwitchOnline,
                        onChanged: (val) => setState(() {
                          _draftAutoSwitchOnline = val;
                          _offlineModeFeedback = null;
                        }),
                      ),
                    ],
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: !_draftAutoSwitchOnline
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border:
                                  Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.timer_outlined,
                                      size: 18,
                                      color: AppConstants.posGreenDark,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Auto-Check Interval',
                                      style: GoogleFonts.inter(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppConstants.posTextDark,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                    const Spacer(),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppConstants.posGreenLight,
                                        borderRadius: BorderRadius.circular(999),
                                        border: Border.all(
                                          color: AppConstants.posGreenBorder,
                                        ),
                                      ),
                                      child: Text(
                                        'Every ${_formatAutoSwitchInterval(_draftAutoSwitchIntervalSeconds)}',
                                        style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppConstants.posGreenDark,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Choose how often the POS checks server connectivity while in Offline Mode (default: 30 Seconds).',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(height: 14),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final sec in SettingsService
                                        .presetAutoSwitchOnlineIntervalsSeconds)
                                      _buildAutoCheckIntervalOption(
                                        key: ValueKey('auto_switch_preset_$sec'),
                                        label: _presetLabelForSeconds(sec),
                                        icon: Icons.schedule_rounded,
                                        selected: !_draftAutoSwitchIsCustom &&
                                            _draftAutoSwitchIntervalSeconds ==
                                                sec,
                                        onTap: () => setState(() {
                                          _draftAutoSwitchIsCustom = false;
                                          _draftAutoSwitchIntervalSeconds = sec;
                                          _offlineModeFeedback = null;
                                        }),
                                      ),
                                    _buildAutoCheckIntervalOption(
                                      key: const ValueKey(
                                        'auto_switch_preset_custom',
                                      ),
                                      label: 'Custom',
                                      icon: Icons.tune_rounded,
                                      selected: _draftAutoSwitchIsCustom,
                                      onTap: () => setState(() {
                                        _draftAutoSwitchIsCustom = true;
                                        final parsedMins = int.tryParse(
                                          _autoSwitchIntervalCtrl.text.trim(),
                                        );
                                        final effectiveMins = (parsedMins !=
                                                    null &&
                                                parsedMins >=
                                                    SettingsService
                                                        .minCustomAutoSwitchOnlineMinutes &&
                                                parsedMins <=
                                                    SettingsService
                                                        .maxCustomAutoSwitchOnlineMinutes)
                                            ? parsedMins
                                            : (_draftAutoSwitchIntervalSeconds /
                                                    60)
                                                .round()
                                                .clamp(
                                                  SettingsService
                                                      .minCustomAutoSwitchOnlineMinutes,
                                                  SettingsService
                                                      .maxCustomAutoSwitchOnlineMinutes,
                                                );
                                        _autoSwitchIntervalCtrl.text =
                                            '$effectiveMins';
                                        _draftAutoSwitchIntervalSeconds =
                                            effectiveMins * 60;
                                        _offlineModeFeedback = null;
                                      }),
                                    ),
                                  ],
                                ),
                                AnimatedSize(
                                  duration: const Duration(milliseconds: 200),
                                  curve: Curves.easeOutCubic,
                                  alignment: Alignment.topLeft,
                                  child: !_draftAutoSwitchIsCustom
                                      ? const SizedBox.shrink()
                                      : Padding(
                                          padding:
                                              const EdgeInsets.only(top: 14),
                                          child: Container(
                                            padding: const EdgeInsets.all(12),
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              border: Border.all(
                                                color: const Color(0xFFE2E8F0),
                                              ),
                                            ),
                                            child: Wrap(
                                              spacing: 12,
                                              runSpacing: 10,
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              children: [
                                                Text(
                                                  'Custom Interval',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppConstants
                                                        .posTextDark,
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                                Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    _buildStepperIconButton(
                                                      key: const ValueKey(
                                                        'auto_switch_interval_dec',
                                                      ),
                                                      icon: Icons.remove_rounded,
                                                      onTap: currentCustomMins >
                                                              SettingsService
                                                                  .minCustomAutoSwitchOnlineMinutes
                                                          ? () =>
                                                              updateCustomMinutes(
                                                                currentCustomMins -
                                                                    1,
                                                              )
                                                          : null,
                                                    ),
                                                    const SizedBox(width: 8),
                                                    SizedBox(
                                                      width: 108,
                                                      child: TextField(
                                                        key: const ValueKey(
                                                          'auto_switch_interval_input',
                                                        ),
                                                        controller:
                                                            _autoSwitchIntervalCtrl,
                                                        keyboardType:
                                                            TextInputType
                                                                .number,
                                                        textAlign:
                                                            TextAlign.center,
                                                        style:
                                                            GoogleFonts.inter(
                                                          fontSize: 14,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color: AppConstants
                                                              .posTextDark,
                                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                        inputFormatters: [
                                                          FilteringTextInputFormatter
                                                              .digitsOnly,
                                                        ],
                                                        onChanged: (val) {
                                                          final parsedMins =
                                                              int.tryParse(
                                                            val.trim(),
                                                          );
                                                          setState(() {
                                                            if (parsedMins !=
                                                                null) {
                                                              _draftAutoSwitchIntervalSeconds =
                                                                  parsedMins *
                                                                      60;
                                                            }
                                                            _offlineModeFeedback =
                                                                null;
                                                          });
                                                        },
                                                        decoration:
                                                            InputDecoration(
                                                          isDense: true,
                                                          suffixText: 'min',
                                                          suffixStyle:
                                                              GoogleFonts.inter(
                                                            fontSize: 11.5,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            color: const Color(
                                                              0xFF64748B,
                                                            ),
                                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                          filled: true,
                                                          fillColor: const Color(
                                                            0xFFF8FAFC,
                                                          ),
                                                          contentPadding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                            horizontal: 10,
                                                            vertical: 10,
                                                          ),
                                                          border:
                                                              OutlineInputBorder(
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                              9,
                                                            ),
                                                            borderSide:
                                                                const BorderSide(
                                                              color: Color(
                                                                0xFFD1D5DB,
                                                              ),
                                                            ),
                                                          ),
                                                          enabledBorder:
                                                              OutlineInputBorder(
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                              9,
                                                            ),
                                                            borderSide:
                                                                const BorderSide(
                                                              color: Color(
                                                                0xFFD1D5DB,
                                                              ),
                                                            ),
                                                          ),
                                                          focusedBorder:
                                                              OutlineInputBorder(
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                              9,
                                                            ),
                                                            borderSide:
                                                                const BorderSide(
                                                              color: AppConstants
                                                                  .posGreen,
                                                              width: 1.5,
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    _buildStepperIconButton(
                                                      key: const ValueKey(
                                                        'auto_switch_interval_inc',
                                                      ),
                                                      icon: Icons.add_rounded,
                                                      onTap: currentCustomMins <
                                                              SettingsService
                                                                  .maxCustomAutoSwitchOnlineMinutes
                                                          ? () =>
                                                              updateCustomMinutes(
                                                                currentCustomMins +
                                                                    1,
                                                              )
                                                          : null,
                                                    ),
                                                  ],
                                                ),
                                                Text(
                                                  'Range: 1–60 minutes',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w500,
                                                    color: const Color(
                                                      0xFF64748B,
                                                    ),
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                ),
                              ],
                            ),
                          ),
                        ),
                ),
              ],
            ),
      footer: _isLoadingOfflineMode
          ? null
          : _cardFooter(
              isDirty: _isOfflineModeDirty,
              isSaving: _isSavingOfflineMode,
              onSave: _saveOfflineModeSettings,
              feedback: _offlineModeFeedback,
              label: 'Save Offline Settings',
            ),
    );
  }

  // ══════════════════════════════════════════════════
  //  PENDING EMERGENCY TRAIN SETTINGS CARD
  // ══════════════════════════════════════════════════

  Future<void> _loadPendingTrainSettings() async {
    if (mounted) {
      setState(() => _isLoadingPendingTrain = true);
    }
    final enabled =
        await SettingsService.instance.getPendingEmergencyTrainEnabled();
    final interval = await SettingsService.instance
        .getPendingEmergencyTrainIntervalSeconds();
    final speed =
        await SettingsService.instance.getPendingEmergencyTrainSpeed();
    final isPreset = SettingsService.presetPendingEmergencyTrainIntervalsSeconds
        .contains(interval);
    final customMins = (interval / 60).round().clamp(
          SettingsService.minCustomPendingEmergencyTrainMinutes,
          SettingsService.maxCustomPendingEmergencyTrainMinutes,
        );
    if (!mounted) return;
    setState(() {
      _savedPendingTrainEnabled = enabled;
      _draftPendingTrainEnabled = enabled;
      _savedPendingTrainIntervalSeconds = interval;
      _draftPendingTrainIntervalSeconds = interval;
      _savedPendingTrainSpeed = speed;
      _draftPendingTrainSpeed = speed;
      _savedPendingTrainIsCustom = !isPreset;
      _draftPendingTrainIsCustom = !isPreset;
      _pendingTrainIntervalCtrl.text = isPreset ? '1' : '$customMins';
      _isLoadingPendingTrain = false;
    });
  }

  Future<void> _savePendingTrainSettings() async {
    final enabled = _draftPendingTrainEnabled;
    int interval = _savedPendingTrainIntervalSeconds;
    final bool isCustom = _draftPendingTrainIsCustom;

    if (enabled) {
      if (isCustom) {
        final raw = _pendingTrainIntervalCtrl.text.trim();
        final parsedMins = int.tryParse(raw);
        if (parsedMins == null ||
            parsedMins < SettingsService.minCustomPendingEmergencyTrainMinutes ||
            parsedMins >
                SettingsService.maxCustomPendingEmergencyTrainMinutes) {
          setState(() {
            _pendingTrainFeedback = const _CardFeedback(
              'Enter a valid custom interval between 1 and 60 minutes.',
              isError: true,
            );
          });
          return;
        }
        interval = parsedMins * 60;
      } else {
        interval = SettingsService.presetPendingEmergencyTrainIntervalsSeconds
                .contains(_draftPendingTrainIntervalSeconds)
            ? _draftPendingTrainIntervalSeconds
            : SettingsService.defaultPendingEmergencyTrainIntervalSeconds;
      }
    }

    setState(() {
      _isSavingPendingTrain = true;
      _pendingTrainFeedback = null;
    });

    final speed = _draftPendingTrainSpeed.clamp(
      SettingsService.minPendingEmergencyTrainSpeed,
      SettingsService.maxPendingEmergencyTrainSpeed,
    );
    if (enabled) {
      await SettingsService.instance.setPendingEmergencyTrainSpeed(speed);
      await SettingsService.instance
          .setPendingEmergencyTrainIntervalSeconds(interval);
    }
    await SettingsService.instance.setPendingEmergencyTrainEnabled(enabled);

    if (!mounted) return;
    final savedIsPreset = SettingsService
        .presetPendingEmergencyTrainIntervalsSeconds
        .contains(interval);
    setState(() {
      _isSavingPendingTrain = false;
      _savedPendingTrainEnabled = enabled;
      _savedPendingTrainIntervalSeconds = interval;
      _draftPendingTrainIntervalSeconds = interval;
      _savedPendingTrainSpeed = speed;
      _draftPendingTrainSpeed = speed;
      _savedPendingTrainIsCustom = !savedIsPreset;
      _draftPendingTrainIsCustom = !savedIsPreset;
      if (!savedIsPreset) {
        _pendingTrainIntervalCtrl.text = '${(interval / 60).round()}';
      }
      _pendingTrainFeedback = _CardFeedback(
        enabled
            ? 'Pending Emergency Train enabled — displays every ${_formatAutoSwitchInterval(interval)} at speed $speed%.'
            : 'Pending Emergency Train disabled.',
      );
    });
  }

  Widget _buildPendingEmergencyTrainCard() {
    final currentCustomMins =
        (int.tryParse(_pendingTrainIntervalCtrl.text.trim()) ??
                (_draftPendingTrainIntervalSeconds / 60).round())
            .clamp(
      SettingsService.minCustomPendingEmergencyTrainMinutes,
      SettingsService.maxCustomPendingEmergencyTrainMinutes,
    );

    void updateCustomMinutes(int mins) {
      final clamped = mins.clamp(
        SettingsService.minCustomPendingEmergencyTrainMinutes,
        SettingsService.maxCustomPendingEmergencyTrainMinutes,
      );
      setState(() {
        _pendingTrainIntervalCtrl.text = '$clamped';
        _draftPendingTrainIntervalSeconds = clamped * 60;
        _pendingTrainFeedback = null;
      });
    }

    return _configCard(
      icon: Icons.train_rounded,
      title: 'Pending Emergency Train',
      subtitle:
          'Show a global scrolling bar below the header for pending Quick Sale, Smart Ordering, and active Delivery orders.',
      child: _isLoadingPendingTrain
          ? _cardLoader()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: _draftPendingTrainEnabled
                        ? const Color(0xFFF0FDF4)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _draftPendingTrainEnabled
                          ? const Color(0xFF86EFAC)
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: _draftPendingTrainEnabled
                              ? AppConstants.posGreenLight
                              : const Color(0xFFE2E8F0),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.train_rounded,
                          size: 20,
                          color: _draftPendingTrainEnabled
                              ? AppConstants.posGreenDark
                              : const Color(0xFF64748B),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Enable Pending Emergency Train',
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              _draftPendingTrainEnabled
                                  ? 'Enabled: Displays pending order numbers, order types, and statuses in a scrolling bar below the header with a quick View counts button.'
                                  : 'Disabled: The train bar is hidden and no background pending-train API requests are sent.',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppConstants.posTextMedium,
                                height: 1.4,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      _buildPosSwitch(
                        key: const ValueKey('pending_emergency_train_toggle'),
                        value: _draftPendingTrainEnabled,
                        onChanged: (val) => setState(() {
                          _draftPendingTrainEnabled = val;
                          _pendingTrainFeedback = null;
                        }),
                      ),
                    ],
                  ),
                ),
                AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topCenter,
                  child: !_draftPendingTrainEnabled
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border:
                                  Border.all(color: const Color(0xFFE2E8F0)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.timer_outlined,
                                      size: 18,
                                      color: AppConstants.posGreenDark,
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      'Train Display Interval',
                                      style: GoogleFonts.inter(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppConstants.posTextDark,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                    const Spacer(),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppConstants.posGreenLight,
                                        borderRadius: BorderRadius.circular(999),
                                        border: Border.all(
                                          color: AppConstants.posGreenBorder,
                                        ),
                                      ),
                                      child: Text(
                                        'Every ${_formatAutoSwitchInterval(_draftPendingTrainIntervalSeconds)}',
                                        style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppConstants.posGreenDark,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Choose how often the scrolling train replays cached pending orders below the header (default: 30 Sec).',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                const SizedBox(height: 14),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    for (final sec in SettingsService
                                        .presetPendingEmergencyTrainIntervalsSeconds)
                                      _buildAutoCheckIntervalOption(
                                        key: ValueKey('pending_train_preset_$sec'),
                                        label: _pendingTrainPresetLabel(sec),
                                        icon: Icons.schedule_rounded,
                                        selected: !_draftPendingTrainIsCustom &&
                                            _draftPendingTrainIntervalSeconds ==
                                                sec,
                                        onTap: () => setState(() {
                                          _draftPendingTrainIsCustom = false;
                                          _draftPendingTrainIntervalSeconds = sec;
                                          _pendingTrainFeedback = null;
                                        }),
                                      ),
                                    _buildAutoCheckIntervalOption(
                                      key: const ValueKey(
                                        'pending_train_preset_custom',
                                      ),
                                      label: 'Custom',
                                      icon: Icons.tune_rounded,
                                      selected: _draftPendingTrainIsCustom,
                                      onTap: () => setState(() {
                                        _draftPendingTrainIsCustom = true;
                                        final parsedMins = int.tryParse(
                                          _pendingTrainIntervalCtrl.text.trim(),
                                        );
                                        final effectiveMins = (parsedMins !=
                                                    null &&
                                                parsedMins >=
                                                    SettingsService
                                                        .minCustomPendingEmergencyTrainMinutes &&
                                                parsedMins <=
                                                    SettingsService
                                                        .maxCustomPendingEmergencyTrainMinutes)
                                            ? parsedMins
                                            : (_draftPendingTrainIntervalSeconds /
                                                    60)
                                                .round()
                                                .clamp(
                                                  SettingsService
                                                      .minCustomPendingEmergencyTrainMinutes,
                                                  SettingsService
                                                      .maxCustomPendingEmergencyTrainMinutes,
                                                );
                                        _pendingTrainIntervalCtrl.text =
                                            '$effectiveMins';
                                        _draftPendingTrainIntervalSeconds =
                                            effectiveMins * 60;
                                        _pendingTrainFeedback = null;
                                      }),
                                    ),
                                  ],
                                ),
                                AnimatedSize(
                                  duration: const Duration(milliseconds: 200),
                                  curve: Curves.easeOutCubic,
                                  alignment: Alignment.topLeft,
                                  child: !_draftPendingTrainIsCustom
                                      ? const SizedBox.shrink()
                                      : Padding(
                                          padding:
                                              const EdgeInsets.only(top: 14),
                                          child: Container(
                                            padding: const EdgeInsets.all(12),
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              border: Border.all(
                                                color: const Color(0xFFE2E8F0),
                                              ),
                                            ),
                                            child: Wrap(
                                              spacing: 12,
                                              runSpacing: 10,
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              children: [
                                                Text(
                                                  'Custom Interval',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppConstants
                                                        .posTextDark,
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                                Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    _buildStepperIconButton(
                                                      key: const ValueKey(
                                                        'pending_train_interval_dec',
                                                      ),
                                                      icon: Icons.remove_rounded,
                                                      onTap: currentCustomMins >
                                                              SettingsService
                                                                  .minCustomPendingEmergencyTrainMinutes
                                                          ? () =>
                                                              updateCustomMinutes(
                                                                currentCustomMins -
                                                                    1,
                                                              )
                                                          : null,
                                                    ),
                                                    const SizedBox(width: 8),
                                                    SizedBox(
                                                      width: 108,
                                                      child: TextField(
                                                        key: const ValueKey(
                                                          'pending_train_interval_input',
                                                        ),
                                                        controller:
                                                            _pendingTrainIntervalCtrl,
                                                        keyboardType:
                                                            TextInputType
                                                                .number,
                                                        textAlign:
                                                            TextAlign.center,
                                                        style:
                                                            GoogleFonts.inter(
                                                          fontSize: 14,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                          color: AppConstants
                                                              .posTextDark,
                                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                        inputFormatters: [
                                                          FilteringTextInputFormatter
                                                              .digitsOnly,
                                                        ],
                                                        onChanged: (val) {
                                                          final parsedMins =
                                                              int.tryParse(
                                                            val.trim(),
                                                          );
                                                          setState(() {
                                                            if (parsedMins !=
                                                                null) {
                                                              _draftPendingTrainIntervalSeconds =
                                                                  parsedMins *
                                                                      60;
                                                            }
                                                            _pendingTrainFeedback =
                                                                null;
                                                          });
                                                        },
                                                        decoration:
                                                            InputDecoration(
                                                          isDense: true,
                                                          suffixText: 'min',
                                                          suffixStyle:
                                                              GoogleFonts.inter(
                                                            fontSize: 11.5,
                                                            fontWeight:
                                                                FontWeight.w600,
                                                            color: const Color(
                                                              0xFF64748B,
                                                            ),
                                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                          filled: true,
                                                          fillColor: const Color(
                                                            0xFFF8FAFC,
                                                          ),
                                                          contentPadding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                            horizontal: 10,
                                                            vertical: 10,
                                                          ),
                                                          border:
                                                              OutlineInputBorder(
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                              9,
                                                            ),
                                                            borderSide:
                                                                const BorderSide(
                                                              color: Color(
                                                                0xFFD1D5DB,
                                                              ),
                                                            ),
                                                          ),
                                                          enabledBorder:
                                                              OutlineInputBorder(
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                              9,
                                                            ),
                                                            borderSide:
                                                                const BorderSide(
                                                              color: Color(
                                                                0xFFD1D5DB,
                                                              ),
                                                            ),
                                                          ),
                                                          focusedBorder:
                                                              OutlineInputBorder(
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                              9,
                                                            ),
                                                            borderSide:
                                                                const BorderSide(
                                                              color: AppConstants
                                                                  .posGreen,
                                                              width: 1.5,
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    _buildStepperIconButton(
                                                      key: const ValueKey(
                                                        'pending_train_interval_inc',
                                                      ),
                                                      icon: Icons.add_rounded,
                                                      onTap: currentCustomMins <
                                                              SettingsService
                                                                  .maxCustomPendingEmergencyTrainMinutes
                                                          ? () =>
                                                              updateCustomMinutes(
                                                                currentCustomMins +
                                                                    1,
                                                              )
                                                          : null,
                                                    ),
                                                  ],
                                                ),
                                                Text(
                                                  'Range: 1–60 minutes',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w500,
                                                    color: const Color(
                                                      0xFF64748B,
                                                    ),
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                ),
                                const SizedBox(height: 14),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: const Color(0xFFE2E8F0),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.speed_rounded,
                                            size: 18,
                                            color: AppConstants.posGreenDark,
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            'Train Scroll Speed',
                                            style: GoogleFonts.inter(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w700,
                                              color: AppConstants.posTextDark,
                                            ).copyWith(
                                              fontFamilyFallback: const [
                                                'Inter',
                                                'NotoSansTamil',
                                              ],
                                            ),
                                          ),
                                          const Spacer(),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: AppConstants.posGreenLight,
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                              border: Border.all(
                                                color:
                                                    AppConstants.posGreenBorder,
                                              ),
                                            ),
                                            child: Text(
                                              '$_draftPendingTrainSpeed% · ${_pendingTrainSpeedLabel(_draftPendingTrainSpeed)}',
                                              style: GoogleFonts.inter(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color:
                                                    AppConstants.posGreenDark,
                                              ).copyWith(
                                                fontFamilyFallback: const [
                                                  'Inter',
                                                  'NotoSansTamil',
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        'Adjust how fast the train scrolls across orders (1 = extremely slow, 100 = very fast). After finishing, it stays visible for 10 seconds and closes smoothly.',
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          color: AppConstants.posTextMedium,
                                        ).copyWith(
                                          fontFamilyFallback: const [
                                            'Inter',
                                            'NotoSansTamil',
                                          ],
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      SliderTheme(
                                        data: SliderTheme.of(context).copyWith(
                                          activeTrackColor:
                                              AppConstants.posGreen,
                                          inactiveTrackColor:
                                              const Color(0xFFE2E8F0),
                                          thumbColor: AppConstants.posGreenDark,
                                          overlayColor: AppConstants.posGreen
                                              .withValues(alpha: 0.14),
                                          trackHeight: 5,
                                        ),
                                        child: Slider(
                                          key: const ValueKey(
                                            'pending_train_speed_slider',
                                          ),
                                          value:
                                              _draftPendingTrainSpeed.toDouble(),
                                          min: SettingsService
                                              .minPendingEmergencyTrainSpeed
                                              .toDouble(),
                                          max: SettingsService
                                              .maxPendingEmergencyTrainSpeed
                                              .toDouble(),
                                          divisions: 99,
                                          label: '$_draftPendingTrainSpeed%',
                                          onChanged: (val) => setState(() {
                                            _draftPendingTrainSpeed = val
                                                .round()
                                                .clamp(
                                                  SettingsService
                                                      .minPendingEmergencyTrainSpeed,
                                                  SettingsService
                                                      .maxPendingEmergencyTrainSpeed,
                                                );
                                            _pendingTrainFeedback = null;
                                          }),
                                        ),
                                      ),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            '1 · Extremely Slow',
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: const Color(0xFF64748B),
                                            ),
                                          ),
                                          Text(
                                            '50 · Normal',
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: const Color(0xFF64748B),
                                            ),
                                          ),
                                          Text(
                                            '100 · Very Fast',
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: const Color(0xFF64748B),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 9,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFFFBEB),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: const Color(0xFFFDE68A),
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.info_outline_rounded,
                                        size: 15,
                                        color: Color(0xFFB45309),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Background API refresh runs every 5 minutes while enabled.',
                                          style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: const Color(0xFF92400E),
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                ),
              ],
            ),
      footer: _isLoadingPendingTrain
          ? null
          : _cardFooter(
              isDirty: _isPendingTrainDirty,
              isSaving: _isSavingPendingTrain,
              onSave: _savePendingTrainSettings,
              feedback: _pendingTrainFeedback,
              label: 'Save Train Settings',
            ),
    );
  }

  // ══════════════════════════════════════════════════
  //  CARD 6 WIDGETS — ROUND-OFF CONFIGURATION
  // ══════════════════════════════════════════════════

  Widget _buildRoundOffSettingsCard() {
    return _configCard(
      icon: Icons.price_change_rounded,
      title: 'Round-Off Settings',
      subtitle:
          'Automatically round payable order amounts to standard cash increments at checkout.',
      child: _isLoadingRoundOff
          ? _cardLoader()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Enable/Disable Switch Row ──
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: _draftRoundOffEnabled
                        ? AppConstants.posGreen.withValues(alpha: 0.06)
                        : const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _draftRoundOffEnabled
                          ? AppConstants.posGreen.withValues(alpha: 0.3)
                          : AppConstants.posBorderMedium,
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Icon(
                              _draftRoundOffEnabled
                                  ? Icons.check_circle_rounded
                                  : Icons.remove_circle_outline_rounded,
                              size: 20,
                              color: _draftRoundOffEnabled
                                  ? AppConstants.posGreenDark
                                  : AppConstants.posTextLight,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Enable Round-Off',
                                    style: GoogleFonts.inter(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                  Text(
                                    _draftRoundOffEnabled
                                        ? 'Active · Final amounts are rounded at checkout'
                                        : 'Disabled · Exact amounts are charged without rounding',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      color: AppConstants.posTextMedium,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      _buildPosSwitch(
                        value: _draftRoundOffEnabled,
                        onChanged: (val) {
                          setState(() {
                            _draftRoundOffEnabled = val;
                            _roundOffFeedback = null;
                          });
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // ── 6 Round-Off Options Grid ──
                Text(
                  'Select Round-Off Rule',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _roundOffOptionCard(
                      type: 'Round Up',
                      value: 0.05,
                      label: 'Nearest +0.05 nickel',
                    ),
                    _roundOffOptionCard(
                      type: 'Round Up',
                      value: 0.10,
                      label: 'Nearest +0.10 dime',
                    ),
                    _roundOffOptionCard(
                      type: 'Round Up',
                      value: 1.00,
                      label: 'Nearest whole +1.00',
                    ),
                    _roundOffOptionCard(
                      type: 'Round Down',
                      value: 0.05,
                      label: 'Nearest -0.05 nickel',
                    ),
                    _roundOffOptionCard(
                      type: 'Round Down',
                      value: 0.10,
                      label: 'Nearest -0.10 dime',
                    ),
                    _roundOffOptionCard(
                      type: 'Round Down',
                      value: 1.00,
                      label: 'Nearest whole -1.00',
                    ),
                  ],
                ),
                const SizedBox(height: 22),

                // ── Live Calculation Preview Box ──
                _buildLiveCalcPreviewBox(),
              ],
            ),
      footer: _isLoadingRoundOff
          ? null
          : _cardFooter(
              isDirty: _isRoundOffDirty,
              isSaving: _isSavingRoundOff,
              onSave: _saveRoundOffSettings,
              feedback: _roundOffFeedback,
              label: 'Save Round-Off Configuration',
            ),
    );
  }

  // ══════════════════════════════════════════════════
  //  CARD 7 WIDGETS — CUSTOMER POINTS CONFIGURATION
  // ══════════════════════════════════════════════════

  Widget _buildPointsSettingsCard() {
    final parsedRate = double.tryParse(_pointsRedeemAmountCtrl.text.trim()) ??
        _savedPointsRedeemAmount;
    final effectiveRate = parsedRate > 0 ? parsedRate : 1.0;
    final rateDisplay = effectiveRate % 1 == 0
        ? effectiveRate.toStringAsFixed(0)
        : effectiveRate.toStringAsFixed(2);

    return _configCard(
      icon: Icons.stars_rounded,
      title: 'Customer Points Settings',
      subtitle:
          'Configure points earned per qualifying completed order and points redemption conversion.',
      child: _isLoadingPoints
          ? _cardLoader()
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Conversion summary pill
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEFF6FF),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFBFDBFE)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.swap_horiz_rounded,
                        size: 18,
                        color: Color(0xFF2563EB),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Redemption Rate: 100 Points = ₹$rateDisplay',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF1D4ED8),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 18),

                LayoutBuilder(
                  builder: (context, constraints) {
                    final isWide = constraints.maxWidth >= 620;
                    final fields = [
                      _buildPointsNumberField(
                        label: 'Points Value',
                        helper: 'Points awarded per qualifying order (default: 100)',
                        controller: _pointsValueCtrl,
                        isInteger: true,
                      ),
                      _buildPointsNumberField(
                        label: 'Minimum Order Amount',
                        helper: 'Minimum order amount to earn points (default: ₹10)',
                        controller: _pointsMinOrderCtrl,
                        prefixText: '₹ ',
                      ),
                      _buildPointsNumberField(
                        label: 'Points Redemption Amount',
                        helper: '₹ value per 100 points (e.g. ₹1, ₹1.25, ₹0.50)',
                        controller: _pointsRedeemAmountCtrl,
                        prefixText: '₹ ',
                        suffixText: ' / 100 pts',
                      ),
                    ];

                    if (isWide) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: fields[0]),
                          const SizedBox(width: 14),
                          Expanded(child: fields[1]),
                          const SizedBox(width: 14),
                          Expanded(child: fields[2]),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        fields[0],
                        const SizedBox(height: 14),
                        fields[1],
                        const SizedBox(height: 14),
                        fields[2],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 16),

                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Wrap(
                    spacing: 16,
                    runSpacing: 6,
                    children: [
                      Text(
                        '100 pts = ₹${(1.0 * effectiveRate).toStringAsFixed(2)}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        '200 pts = ₹${(2.0 * effectiveRate).toStringAsFixed(2)}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        '500 pts = ₹${(5.0 * effectiveRate).toStringAsFixed(2)}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        '1,000 pts = ₹${(10.0 * effectiveRate).toStringAsFixed(2)}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
              ],
            ),
      footer: _isLoadingPoints
          ? null
          : _cardFooter(
              isDirty: _isPointsDirty,
              isSaving: _isSavingPoints,
              onSave: _savePointsSettings,
              feedback: _pointsFeedback,
              label: 'Save Points Configuration',
            ),
    );
  }

  Widget _buildPointsNumberField({
    required String label,
    required String helper,
    required TextEditingController controller,
    bool isInteger = false,
    String? prefixText,
    String? suffixText,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          keyboardType: isInteger
              ? TextInputType.number
              : const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(
              isInteger ? RegExp(r'^\d*') : RegExp(r'^\d*\.?\d{0,2}'),
            ),
          ],
          onChanged: (_) => setState(() => _pointsFeedback = null),
          style: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          decoration: InputDecoration(
            prefixText: prefixText,
            suffixText: suffixText,
            prefixStyle: GoogleFonts.inter(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            suffixStyle: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppConstants.posTextLight,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: const BorderSide(color: Color(0xFFD1D5DB)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide:
                  const BorderSide(color: AppConstants.posGreen, width: 1.6),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          helper,
          style: GoogleFonts.inter(
            fontSize: 11,
            color: AppConstants.posTextLight,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );
  }

  Widget _roundOffOptionCard({
    required String type,
    required double value,
    required String label,
  }) {
    final isSelected = _draftRoundOffType == type &&
        (_draftRoundOffValue - value).abs() < 0.0001;
    final isUp = type == 'Round Up';

    return InkWell(
      onTap: () {
        setState(() {
          _draftRoundOffType = type;
          _draftRoundOffValue = value;
          _roundOffFeedback = null;
        });
      },
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 175,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected
              ? AppConstants.posGreen.withValues(alpha: 0.07)
              : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected
                ? AppConstants.posGreen
                : AppConstants.posBorderMedium,
            width: isSelected ? 2.0 : 1.0,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: AppConstants.posGreen.withValues(alpha: 0.12),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  )
                ]
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: isUp
                        ? const Color(0xFFEFF6FF)
                        : const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: isUp
                          ? const Color(0xFFBFDBFE)
                          : const Color(0xFFFDE68A),
                    ),
                  ),
                  child: Text(
                    type.toUpperCase(),
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: isUp
                          ? const Color(0xFF1D4ED8)
                          : const Color(0xFF92400E),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                if (isSelected)
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: AppConstants.posGreen,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              value.toStringAsFixed(2),
              style: GoogleFonts.inter(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 11,
                color: AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLiveCalcPreviewBox() {
    final preview = OrderPricing.computeRoundOff(
      amount: _testCalcAmount,
      enabled: _draftRoundOffEnabled,
      type: _draftRoundOffType,
      value: _draftRoundOffValue,
    );

    return Container(
      constraints: const BoxConstraints(maxWidth: 480),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              Text(
                'Live Calculation Preview',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Test amount: \$',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  SizedBox(
                    width: 75,
                    height: 28,
                    child: TextFormField(
                      controller: _testCalcAmountCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      onChanged: (val) {
                        setState(() {
                          _testCalcAmount = double.tryParse(val) ?? 0.0;
                        });
                      },
                      decoration: InputDecoration(
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        filled: true,
                        fillColor: Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: const BorderSide(
                              color: AppConstants.posBorderMedium),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide: const BorderSide(
                              color: AppConstants.posBorderMedium),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          _previewCalcRow(
            'Original Amount',
            '\$${preview.originalAmount.toStringAsFixed(2)}',
          ),
          const SizedBox(height: 6),
          _previewCalcRow(
            'Round-Off Adjustment',
            preview.roundOffAmount > 0
                ? '+\$${preview.roundOffAmount.toStringAsFixed(2)}'
                : preview.roundOffAmount < 0
                    ? '-\$${preview.roundOffAmount.abs().toStringAsFixed(2)}'
                    : '\$0.00',
            textColor: preview.roundOffAmount > 0
                ? AppConstants.posGreenDark
                : preview.roundOffAmount < 0
                    ? AppConstants.posRed
                    : AppConstants.posTextMedium,
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Divider(height: 1, thickness: 1, color: Color(0xFFE5E7EB)),
          ),
          _previewCalcRow(
            'Final Payable Amount',
            '\$${preview.payableAmount.toStringAsFixed(2)}',
            isBold: true,
            textColor: AppConstants.posGreenDark,
          ),
        ],
      ),
    );
  }

  Widget _previewCalcRow(String label, String value,
      {bool isBold = false, Color? textColor}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: isBold ? 14 : 12.5,
            fontWeight: isBold ? FontWeight.w700 : FontWeight.w500,
            color:
                isBold ? AppConstants.posTextDark : AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        Text(
          value,
          style: GoogleFonts.inter(
            fontSize: isBold ? 15 : 13,
            fontWeight: isBold ? FontWeight.w800 : FontWeight.w700,
            color: textColor ?? AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );
  }
}

class _GridBackgroundPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..strokeWidth = 1.0;

    const double step = 20.0;
    for (double x = 0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Bidirectional scrollable viewport for Fixed Mode in Floor Plan Settings.
/// Allows vertical and horizontal scrolling across the entire floor plan.
class _FixedModeFloorPlanViewport extends StatefulWidget {
  final Widget child;

  const _FixedModeFloorPlanViewport({
    required this.child,
  });

  @override
  State<_FixedModeFloorPlanViewport> createState() => _FixedModeFloorPlanViewportState();
}

class _FixedModeFloorPlanViewportState extends State<_FixedModeFloorPlanViewport> {
  final ScrollController _verticalController = ScrollController();
  final ScrollController _horizontalController = ScrollController();

  @override
  void dispose() {
    _verticalController.dispose();
    _horizontalController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScrollConfiguration(
      behavior: const MaterialScrollBehavior().copyWith(
        dragDevices: {
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
        },
      ),
      child: Scrollbar(
        controller: _verticalController,
        thumbVisibility: true,
        trackVisibility: true,
        notificationPredicate: (notif) => notif.metrics.axis == Axis.vertical,
        child: Scrollbar(
          controller: _horizontalController,
          thumbVisibility: true,
          trackVisibility: true,
          notificationPredicate: (notif) => notif.metrics.axis == Axis.horizontal,
          child: SingleChildScrollView(
            controller: _verticalController,
            scrollDirection: Axis.vertical,
            physics: const AlwaysScrollableScrollPhysics(),
            child: SingleChildScrollView(
              controller: _horizontalController,
              scrollDirection: Axis.horizontal,
              physics: const AlwaysScrollableScrollPhysics(),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}



