import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../constants/pos_sections.dart';
import '../models/business_module_config.dart';
import '../services/app_mode_controller.dart';
import '../services/business_module_service.dart';
import '../widgets/offline_module_restricted_card.dart';
import '../widgets/smooth_sliding_toggle.dart';
import 'kitchen_in_screen.dart';
import 'kitchen_in_t_screen.dart';
import 'kitchen_mode_screen.dart';
import 'ods_screen.dart';
import 'smart_ordering_screen.dart';

/// Available tabs under the unified View Orders screen.
enum ViewOrdersTab {
  kitchenIn,
  kitchenInT,
  smartOrdering,
}

/// Unified View Orders screen hosting Kitchen In, Kitchen In (T), and Smart Ordering
/// under a common header with dedicated tabs, KDS Mode, ODS Mode, and Refresh buttons.
class ViewOrdersScreen extends StatefulWidget {
  final VoidCallback? onMenuToggle;
  final VoidCallback? onOpenOfflineHistory;
  final VoidCallback? onOpenQuickSale;

  const ViewOrdersScreen({
    super.key,
    this.onMenuToggle,
    this.onOpenOfflineHistory,
    this.onOpenQuickSale,
  });

  @override
  State<ViewOrdersScreen> createState() => _ViewOrdersScreenState();
}

class _ViewOrdersScreenState extends State<ViewOrdersScreen> {
  ViewOrdersTab _selectedTab = ViewOrdersTab.kitchenIn;

  final GlobalKey<KitchenInScreenState> _kitchenInKey = GlobalKey<KitchenInScreenState>();
  final GlobalKey<KitchenInTScreenState> _kitchenInTKey = GlobalKey<KitchenInTScreenState>();
  final GlobalKey<SmartOrderingScreenState> _smartOrderingKey = GlobalKey<SmartOrderingScreenState>();

  @override
  void initState() {
    super.initState();
    _validateInitialTab();
  }

  void _validateInitialTab() {
    final isDineIn = BusinessModuleService.instance.isDineInEnabled();
    final isSmartOrdering = BusinessModuleService.instance.isSmartOrderingEnabled();

    if (_selectedTab == ViewOrdersTab.kitchenIn && !isDineIn) {
      _selectedTab = ViewOrdersTab.kitchenInT;
    } else if (_selectedTab == ViewOrdersTab.smartOrdering && !isSmartOrdering) {
      _selectedTab = isDineIn ? ViewOrdersTab.kitchenIn : ViewOrdersTab.kitchenInT;
    }
  }

  void _refreshCurrentTab() {
    switch (_selectedTab) {
      case ViewOrdersTab.kitchenIn:
        _kitchenInKey.currentState?.refreshOrders();
        break;
      case ViewOrdersTab.kitchenInT:
        _kitchenInTKey.currentState?.refreshOrders();
        break;
      case ViewOrdersTab.smartOrdering:
        _smartOrderingKey.currentState?.refreshOrders();
        break;
    }
  }

  void _openKdsMode() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const KitchenModeScreen(
          initialTab: KitchenModeTab.both,
        ),
      ),
    ).then((_) => _refreshCurrentTab());
  }

  void _openOdsMode() {
    final initialTab = _selectedTab == ViewOrdersTab.kitchenIn
        ? OdsModeTab.dineIn
        : OdsModeTab.quickSale;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OdsScreen(
          initialTab: initialTab,
        ),
      ),
    ).then((_) => _refreshCurrentTab());
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<BusinessModuleConfig>(
      valueListenable: BusinessModuleService.instance.configNotifier,
      builder: (context, moduleConfig, _) {
        final isDineIn = moduleConfig.isDineInEnabled;
        final isSmartOrdering = moduleConfig.isSmartOrderingEnabled;

        // Auto-correct if current tab became disabled
        if (_selectedTab == ViewOrdersTab.kitchenIn && !isDineIn) {
          _selectedTab = ViewOrdersTab.kitchenInT;
        } else if (_selectedTab == ViewOrdersTab.smartOrdering && !isSmartOrdering) {
          _selectedTab = isDineIn ? ViewOrdersTab.kitchenIn : ViewOrdersTab.kitchenInT;
        }

        return Scaffold(
          backgroundColor: AppConstants.posBackground,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildCommonHeader(
                isDineIn: isDineIn,
                isSmartOrdering: isSmartOrdering,
              ),
              Expanded(
                child: ValueListenableBuilder<PosConnectionMode>(
                  valueListenable: AppModeController.instance.modeNotifier,
                  builder: (_, mode, _) {
                    if (mode == PosConnectionMode.offline) {
                      final activeSection = switch (_selectedTab) {
                        ViewOrdersTab.kitchenIn => PosSection.kitchenIn,
                        ViewOrdersTab.kitchenInT => PosSection.kitchenInT,
                        ViewOrdersTab.smartOrdering => PosSection.smartOrdering,
                      };
                      return OfflineModuleRestrictedCard(
                        moduleName: OfflineModuleRestrictedCard.labelForSection(
                          activeSection,
                        ),
                        moduleIcon: activeSection.icon,
                        onOpenOfflineHistory: widget.onOpenOfflineHistory,
                        onOpenQuickSale: widget.onOpenQuickSale,
                      );
                    }
                    return IndexedStack(
                      index: _selectedTab.index,
                      children: [
                        KitchenInScreen(
                          key: _kitchenInKey,
                          onMenuToggle: widget.onMenuToggle,
                          showTopBar: false,
                        ),
                        KitchenInTScreen(
                          key: _kitchenInTKey,
                          onMenuToggle: widget.onMenuToggle,
                          showTopBar: false,
                        ),
                        SmartOrderingScreen(
                          key: _smartOrderingKey,
                          onMenuToggle: widget.onMenuToggle,
                          showTopBar: false,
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

  Widget _buildCommonHeader({
    required bool isDineIn,
    required bool isSmartOrdering,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          bottom: BorderSide(color: Color(0xFFE5E7EB)),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompact = constraints.maxWidth < 840;

          final leftContent = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.onMenuToggle != null) ...[
                IconButton(
                  icon: const Icon(Icons.menu_rounded, color: AppConstants.posTextDark),
                  onPressed: widget.onMenuToggle,
                  tooltip: 'Toggle sidebar',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
                ),
                const SizedBox(width: 8),
              ],
              _buildTabsSegment(
                isDineIn: isDineIn,
                isSmartOrdering: isSmartOrdering,
              ),
            ],
          );

          final rightContent = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // ODS Mode button
              ElevatedButton.icon(
                onPressed: _openOdsMode,
                icon: const Icon(Icons.display_settings_rounded, size: 18, color: Colors.white),
                label: Text(
                  'ODS Mode',
                  style: GoogleFonts.inter(
                    fontSize: isCompact ? 12 : 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF6366F1),
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompact ? 10 : 14,
                    vertical: isCompact ? 10 : 12,
                  ),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  elevation: 0,
                ),
              ),
              const SizedBox(width: 8),

              // KDS Mode button
              ElevatedButton.icon(
                onPressed: _openKdsMode,
                icon: const Icon(Icons.fullscreen_rounded, size: 18, color: Colors.white),
                label: Text(
                  'KDS Mode',
                  style: GoogleFonts.inter(
                    fontSize: isCompact ? 12 : 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompact ? 10 : 14,
                    vertical: isCompact ? 10 : 12,
                  ),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  elevation: 0,
                ),
              ),
              const SizedBox(width: 8),

              // Refresh button
              OutlinedButton.icon(
                onPressed: _refreshCurrentTab,
                icon: const Icon(Icons.refresh_rounded, size: 18, color: AppConstants.posGreen),
                label: Text(
                  'Refresh',
                  style: GoogleFonts.inter(
                    fontSize: isCompact ? 12 : 13,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: OutlinedButton.styleFrom(
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompact ? 10 : 14,
                    vertical: isCompact ? 10 : 12,
                  ),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  side: const BorderSide(color: Color(0xFFE5E7EB)),
                ),
              ),
            ],
          );

          if (!isCompact) {
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                leftContent,
                rightContent,
              ],
            );
          }

          return SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 10,
              children: [
                leftContent,
                rightContent,
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildTabsSegment({
    required bool isDineIn,
    required bool isSmartOrdering,
  }) {
    final items = <SmoothToggleItem<ViewOrdersTab>>[
      if (isDineIn)
        const SmoothToggleItem(
          value: ViewOrdersTab.kitchenIn,
          label: 'Kitchen In',
          icon: Icons.restaurant_rounded,
          key: ValueKey('tab_kitchen_in'),
        ),
      const SmoothToggleItem(
        value: ViewOrdersTab.kitchenInT,
        label: 'Kitchen In (T)',
        icon: Icons.takeout_dining_rounded,
        key: ValueKey('tab_kitchen_in_t'),
      ),
      if (isSmartOrdering)
        const SmoothToggleItem(
          value: ViewOrdersTab.smartOrdering,
          label: 'Smart Ordering',
          icon: Icons.phone_android_rounded,
          key: ValueKey('tab_smart_ordering'),
        ),
    ];

    return SmoothSlidingToggle<ViewOrdersTab>(
      items: items,
      selectedValue: _selectedTab,
      itemWidth: 155,
      height: 42,
      backgroundColor: const Color(0xFFF3F4F6),
      activeTextColor: AppConstants.posTextDark,
      inactiveTextColor: AppConstants.posTextMedium,
      activeIconColor: AppConstants.posGreen,
      inactiveIconColor: AppConstants.posTextMedium,
      borderRadius: BorderRadius.circular(10),
      indicatorBorderRadius: BorderRadius.circular(8),
      onValueChanged: (tab) {
        if (_selectedTab != tab) {
          setState(() => _selectedTab = tab);
        }
      },
    );
  }
}
