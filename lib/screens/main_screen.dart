import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../constants/pos_sections.dart';
import '../models/user_model.dart';
import '../models/business_module_config.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/barcode_scanner_service.dart';
import '../services/business_module_service.dart';
import '../services/cash_float_service.dart';
import '../services/offline_sync_service.dart';
import '../services/terminal_service.dart';
import '../services/today_report_background_service.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/app_header.dart';
import '../widgets/cash_float/close_shift_dialog.dart';
import '../widgets/cash_float/drawer_status_pill.dart';
import '../widgets/cash_float/register_closed_dialog.dart';
import '../widgets/offline_module_restricted_card.dart';
import '../widgets/sidebar_widget.dart';
import '../widgets/today_report_notification_banner.dart';
import '../screens/barcode_scanner_screen.dart';
import '../screens/quick_sale_screen.dart';
import '../screens/inventory_screen.dart';
import '../screens/category_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/dine_in_screen.dart';
import '../screens/kitchen_in_screen.dart';
import '../screens/kitchen_in_t_screen.dart';
import '../screens/smart_ordering_screen.dart';
import '../screens/delivery_screen.dart';
import '../screens/sales_history_screen.dart';
import '../screens/offline_sales_history_screen.dart';
import '../screens/printers_screen.dart';
import '../screens/reports_screen.dart';
import '../screens/analytics_dashboard_screen.dart';
import '../screens/dashboard_screen.dart';
import '../screens/account_screen.dart';
import '../screens/terminals_screen.dart';
import '../screens/cash_shifts_screen.dart';
import '../screens/stock_management_screen.dart';
import '../screens/view_orders_screen.dart';
import '../screens/sales_commission_screen.dart';
import '../services/settings_service.dart';

/// Root POS screen: a fixed header across the top, the sidebar on the left,
/// and the active section's content filling the rest.
///
/// Defaults to Quick Sale after login.
class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  PosSection _selectedSection = PosSection.quickSale;

  /// True  → list view  (icon + label, 220 px wide)
  /// False → grid view  (icon only,    72 px wide)
  bool _isListView = true;

  /// Incremented when switching Online -> Offline so DashboardScreen
  /// reinitializes cleanly even if it is already selected.
  int _modeRevision = 0;

  UserModel? _currentUser;

  @override
  void initState() {
    super.initState();
    _loadUser();
    AuthService.instance.activeUserNotifier.addListener(_onActiveUserChanged);
    OfflineSyncService.instance.autoSwitchReportNotifier
        .addListener(_onAutoSwitchOnlineCompleted);
    SettingsService.instance.getViewOrdersMode().then((_) {
      if (mounted) setState(() {});
    });
    SettingsService.instance.syncRevision.addListener(_onSettingsSynced);

    // Started from the shell rather than from `main()`: this installs a
    // keyboard handler, and over the login screen every keystroke belongs to a
    // password field. Started here rather than from the Barcode Scanner screen
    // because a scan has to reach an open Dine-In or Quick Sale cart whether or
    // not anyone has visited the settings screen this session.
    BarcodeScannerService.instance.start();

    // Refresh cash register status & live balance on screen mount
    CashFloatService.instance.checkStatus().then((status) {
      if (status.isOpen) {
        CashFloatService.instance.fetchCurrentShift();
      }
    });
  }

  Future<void> _loadUser() async {
    final user = await AuthService.instance.getStoredUser();
    if (mounted) setState(() => _currentUser = user);
  }

  @override
  void dispose() {
    AuthService.instance.activeUserNotifier.removeListener(_onActiveUserChanged);
    OfflineSyncService.instance.autoSwitchReportNotifier
        .removeListener(_onAutoSwitchOnlineCompleted);
    SettingsService.instance.syncRevision.removeListener(_onSettingsSynced);
    super.dispose();
  }

  void _onActiveUserChanged() {
    final nextUser = AuthService.instance.activeUserNotifier.value;
    if (mounted) {
      setState(() => _currentUser = nextUser);
    }
  }

  void _onSettingsSynced() {
    if (mounted) setState(() {});
  }

  void _onAutoSwitchOnlineCompleted() {
    final report = OfflineSyncService.instance.autoSwitchReportNotifier.value;
    if (!mounted || report == null) return;
    OfflineSyncService.instance.autoSwitchReportNotifier.value = null;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Automatically switched to Online Mode. ${report.message}',
            style: GoogleFonts.inter(
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
          backgroundColor: report.ok
              ? AppConstants.posGreenDark
              : const Color(0xFFD97706),
          duration: const Duration(seconds: 5),
        ),
      );
  }

  void _toggleSidebar() {
    setState(() => _isListView = !_isListView);
  }

  void _selectSection(PosSection section) {
    if (section == PosSection.cashDrawer) {
      DrawerStatusPill.openMenu(context);
      return;
    }
    if (section == PosSection.closeSale) {
      _handleCloseSale();
      return;
    }
    if (_selectedSection == section) return;

    // Reset transient preview banner state when navigating away from Reports
    // while keeping active background jobs and unviewed DataJson reports intact.
    if (_selectedSection == PosSection.reports) {
      unawaited(TodayReportBackgroundService.instance.clearAfterViewing());
    }
    setState(() => _selectedSection = section);
  }

  void _handleSwitchedToOffline() {
    if (!mounted) return;
    if (_selectedSection == PosSection.reports) {
      unawaited(TodayReportBackgroundService.instance.clearAfterViewing());
    }
    setState(() {
      _modeRevision++;
      _selectedSection = PosSection.dashboard;
    });
  }

  Future<void> _handleViewGeneratedTodayReport() async {
    await TodayReportBackgroundService.instance.openBannerReportForView();
    if (!mounted) return;
    if (_selectedSection != PosSection.reports) {
      setState(() => _selectedSection = PosSection.reports);
    }
  }

  Future<void> _handleCloseSale() async {
    final terminal = TerminalService.instance.current;
    if (terminal == null || !terminal.isPrimary) {
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.info_outline_rounded, color: Color(0xFFD97706)),
              const SizedBox(width: 10),
              Text(
                'Close Sale Restricted',
                style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16),
              ),
            ],
          ),
          content: Text(
            'Close Sale can only be performed from the Primary Terminal, which owns the physical cash drawer.',
            style: GoogleFonts.inter(fontSize: 13.5),
          ),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppConstants.posGreen,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    final result = await CashFloatService.instance.fetchCurrentShiftWithStatus();
    if (!mounted) return;

    if (!result.requestSucceeded) {
      ApiErrorToaster.show(context, isOffline: result.isOffline);
      return;
    }

    if (!result.isOpen || result.shift == null) {
      await RegisterClosedDialog.showSetupPrompt(context);
      return;
    }

    await CloseShiftDialog.show(context);
  }

  List<PosSection> get _primarySections {
    final isDineIn = BusinessModuleService.instance.isDineInEnabled();
    final isSmartOrdering = BusinessModuleService.instance.isSmartOrderingEnabled();
    final isFoodDelivery = BusinessModuleService.instance.isFoodDeliveryEnabled();
    final isCommonView = SettingsService.instance.cachedViewOrdersMode == SettingsService.kViewOrdersModeCommon;

    if (isCommonView) {
      return [
        PosSection.dashboard,
        if (isDineIn) PosSection.dineIn,
        PosSection.quickSale,
        PosSection.viewOrders,
        if (isFoodDelivery) PosSection.delivery,
      ];
    }

    return kSidebarPrimarySections.where((section) {
      if (!isDineIn && (section == PosSection.dineIn || section == PosSection.kitchenIn)) {
        return false;
      }
      if (!isSmartOrdering && section == PosSection.smartOrdering) {
        return false;
      }
      if (!isFoodDelivery && section == PosSection.delivery) {
        return false;
      }
      return true;
    }).toList();
  }

  List<PosSection> get _bottomSections {
    final isAdmin = _currentUser?.isAdmin ?? false;
    final isPrinters = BusinessModuleService.instance.isPrintersEnabled();
    final isBarcode = BusinessModuleService.instance.isBarcodeEnabled();

    return kSidebarBottomSections.where((s) {
      if (s == PosSection.account && !isAdmin) return false;
      if (s == PosSection.printers && !isPrinters) return false;
      if (s == PosSection.barcodeScanner && !isBarcode) return false;
      return true;
    }).toList();
  }

  Widget _buildContent(PosConnectionMode connectionMode) {
    if (connectionMode == PosConnectionMode.offline &&
        kOfflineRestrictedSections.contains(_selectedSection)) {
      return OfflineModuleRestrictedCard(
        moduleName: OfflineModuleRestrictedCard.labelForSection(_selectedSection),
        moduleIcon: _selectedSection.icon,
        onOpenOfflineHistory: () =>
            _selectSection(PosSection.offlineSalesHistory),
        onOpenQuickSale: () => _selectSection(PosSection.quickSale),
      );
    }

    switch (_selectedSection) {
      case PosSection.dashboard:
        // "New Order" on the dashboard jumps straight to Quick Sale.
        return DashboardScreen(
          key: ValueKey('dashboard_$_modeRevision'),
          onNewOrder: () => _selectSection(PosSection.quickSale),
        );
      case PosSection.dineIn:
        // Both ordering screens are header-free — the sidebar is collapsed
        // from its own toggle rather than from inside the screen.
        return const DineInScreen();
      case PosSection.quickSale:
        return const QuickSaleScreen();
      case PosSection.kitchenIn:
        return KitchenInScreen(onMenuToggle: _toggleSidebar);
      case PosSection.kitchenInT:
        // Not keyed on the live-order counter: this board subscribes to the
        // order stream itself and merges arrivals in place. Remounting it here
        // as well would refetch twice and throw away the operator's scroll
        // position — and would only fire on a Primary terminal, which is
        // exactly the gap the screen's own subscription closes.
        return KitchenInTScreen(onMenuToggle: _toggleSidebar);
      case PosSection.smartOrdering:
        return SmartOrderingScreen(onMenuToggle: _toggleSidebar);
      case PosSection.delivery:
        return DeliveryScreen(onMenuToggle: _toggleSidebar);
      case PosSection.viewOrders:
        return ViewOrdersScreen(
          onMenuToggle: _toggleSidebar,
          onOpenOfflineHistory: () =>
              _selectSection(PosSection.offlineSalesHistory),
          onOpenQuickSale: () => _selectSection(PosSection.quickSale),
        );
      case PosSection.salesHistory:
        return SalesHistoryScreen(
          onMenuToggle: _toggleSidebar,
        );
      case PosSection.offlineSalesHistory:
        return const OfflineSalesHistoryScreen();
      case PosSection.cashShifts:
        return const CashShiftsScreen(showDrawerPill: false);
      case PosSection.inventory:
        return const InventoryScreen();
      case PosSection.categories:
        return const CategoryScreen();
      case PosSection.reports:
        return const ReportsScreen();
      case PosSection.analysis:
        return const AnalyticsDashboardScreen();
      case PosSection.barcodeScanner:
        return BarcodeScannerScreen(onMenuToggle: _toggleSidebar);
      case PosSection.printers:
        return PrintersScreen(onMenuToggle: _toggleSidebar);
      case PosSection.cashDrawer:
      case PosSection.closeSale:
        return const QuickSaleScreen();
      case PosSection.account:
        final isAdmin = _currentUser?.isAdmin ?? false;
        if (!isAdmin) {
          return const QuickSaleScreen();
        }
        return const AccountScreen();
      case PosSection.settings:
        return const SettingsScreen();
      case PosSection.terminals:
        return const TerminalsScreen();
      case PosSection.stockManagement:
        return const StockManagementScreen();
      case PosSection.salesCommission:
        return const SalesCommissionScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BusinessModuleConfig>(
      valueListenable: BusinessModuleService.instance.configNotifier,
      builder: (context, moduleConfig, _) {
        final primary = _primarySections;
        final bottom = _bottomSections;
        final isCommonView = SettingsService.instance.cachedViewOrdersMode == SettingsService.kViewOrdersModeCommon;

        // Auto-switch between individual order sections and View Orders when mode changes
        if (isCommonView &&
            (_selectedSection == PosSection.kitchenIn ||
             _selectedSection == PosSection.kitchenInT ||
             _selectedSection == PosSection.smartOrdering)) {
          _selectedSection = PosSection.viewOrders;
        } else if (!isCommonView && _selectedSection == PosSection.viewOrders) {
          _selectedSection = moduleConfig.isDineInEnabled ? PosSection.kitchenIn : PosSection.kitchenInT;
        }

        // If the selected section is hidden due to module deactivation, fall back to Quick Sale
        final isSectionDisabled = (_selectedSection == PosSection.dineIn && !moduleConfig.isDineInEnabled) ||
            (_selectedSection == PosSection.kitchenIn && !moduleConfig.isDineInEnabled) ||
            (_selectedSection == PosSection.smartOrdering && !moduleConfig.isSmartOrderingEnabled) ||
            (_selectedSection == PosSection.delivery && !moduleConfig.isFoodDeliveryEnabled) ||
            (_selectedSection == PosSection.printers && !moduleConfig.isPrintersEnabled) ||
            (_selectedSection == PosSection.barcodeScanner && !moduleConfig.isBarcodeEnabled) ||
            (_selectedSection == PosSection.analysis && !moduleConfig.isAnalyticsEnabled) ||
            (_selectedSection == PosSection.stockManagement && !moduleConfig.isStockManagementEnabled) ||
            (_selectedSection == PosSection.salesCommission && !moduleConfig.isSalesCommissionEnabled);

        if (isSectionDisabled) {
          _selectedSection = PosSection.quickSale;
        }

        return Scaffold(
          backgroundColor: AppConstants.posBackground,
          body: Column(
            children: [
              // Fixed across every section — the body below is what swaps.
              AppHeader(
                activeSection: _selectedSection,
                onSectionSelected: _selectSection,
                onSwitchedToOffline: _handleSwitchedToOffline,
              ),
              Expanded(
                child: Row(
                  children: [
                    SidebarWidget(
                      selectedSection: _selectedSection,
                      isListView: _isListView,
                      primarySections: primary,
                      bottomSections: bottom,
                      onSectionSelected: _selectSection,
                      onToggleToList: () => setState(() => _isListView = true),
                      onToggleToGrid: () => setState(() => _isListView = false),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          ListenableBuilder(
                            listenable: TodayReportBackgroundService.instance,
                            builder: (context, _) {
                              final bg = TodayReportBackgroundService.instance;
                              final bannerReport = bg.bannerReport;
                              if (!bg.showNotificationBanner ||
                                  bannerReport == null) {
                                return const SizedBox.shrink();
                              }
                              return TodayReportNotificationBanner(
                                report: bannerReport,
                                onView: _handleViewGeneratedTodayReport,
                                onClose: () => unawaited(
                                  bg.dismissNotificationAndClear(),
                                ),
                              );
                            },
                          ),
                          Expanded(
                            child: ValueListenableBuilder<PosConnectionMode>(
                              valueListenable:
                                  AppModeController.instance.modeNotifier,
                              builder: (_, mode, _) => _buildContent(mode),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
