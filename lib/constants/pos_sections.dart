import 'package:flutter/material.dart';

/// Every navigable area of the POS shell.
///
/// Navigation is keyed on this enum rather than list indices so the sidebar and
/// the header's Settings dropdown can offer different subsets of the same
/// sections without either side having to know the other's ordering.
enum PosSection {
  dashboard,
  dineIn,
  quickSale,
  kitchenIn,
  kitchenInT,
  smartOrdering,
  delivery,
  salesHistory,
  offlineSalesHistory,
  cashShifts,
  inventory,
  categories,
  reports,
  analysis,
  barcodeScanner,
  printers,
  cashDrawer,
  closeSale,
  account,
  settings,
  terminals,
  stockManagement,
  viewOrders,
  salesCommission,
}

extension PosSectionInfo on PosSection {
  /// Label shown in the sidebar, the Settings dropdown and tooltips.
  String get title {
    switch (this) {
      case PosSection.dashboard:
        return 'Dashboard';
      case PosSection.dineIn:
        return 'Dine In';
      case PosSection.quickSale:
        return 'Quick Sale';
      case PosSection.kitchenIn:
        return 'Kitchen In';
      case PosSection.kitchenInT:
        return 'Kitchen In (T)';
      case PosSection.smartOrdering:
        return 'Smart Ordering';
      case PosSection.delivery:
        return 'Delivery';
      case PosSection.salesHistory:
        return 'Sales History';
      case PosSection.offlineSalesHistory:
        return 'Offline Sales History';
      case PosSection.cashShifts:
        return 'Cash Register Shifts';
      case PosSection.inventory:
        return 'Inventory';
      case PosSection.categories:
        return 'Category';
      case PosSection.reports:
        return 'Reports';
      case PosSection.analysis:
        return 'Analysis';
      case PosSection.barcodeScanner:
        return 'Barcode Scanner';
      case PosSection.printers:
        return 'Printers';
      case PosSection.cashDrawer:
        return 'Cash Drawer';
      case PosSection.closeSale:
        return 'Close Sale';
      case PosSection.account:
        return 'Account';
      case PosSection.settings:
        return 'Settings and POS Configuration';
      case PosSection.terminals:
        return 'Terminals';
      case PosSection.stockManagement:
        return 'Stock Management';
      case PosSection.viewOrders:
        return 'View Orders';
      case PosSection.salesCommission:
        return 'Sales Commission';
    }
  }

  IconData get icon {
    switch (this) {
      case PosSection.dashboard:
        return Icons.dashboard_rounded;
      case PosSection.dineIn:
        return Icons.table_restaurant_rounded;
      case PosSection.quickSale:
        return Icons.point_of_sale_rounded;
      case PosSection.kitchenIn:
        return Icons.kitchen_rounded;
      case PosSection.kitchenInT:
        return Icons.tablet_mac_rounded;
      case PosSection.smartOrdering:
        return Icons.smartphone_rounded;
      case PosSection.delivery:
        return Icons.delivery_dining_rounded;
      case PosSection.salesHistory:
        return Icons.history_rounded;
      case PosSection.offlineSalesHistory:
        return Icons.offline_pin_rounded;
      case PosSection.cashShifts:
        return Icons.account_balance_wallet_rounded;
      case PosSection.inventory:
        return Icons.inventory_2_rounded;
      case PosSection.categories:
        return Icons.category_rounded;
      case PosSection.reports:
        return Icons.summarize_rounded;
      case PosSection.analysis:
        return Icons.analytics_rounded;
      case PosSection.barcodeScanner:
        return Icons.qr_code_scanner_rounded;
      case PosSection.printers:
        return Icons.print_rounded;
      case PosSection.cashDrawer:
        return Icons.payments_rounded;
      case PosSection.closeSale:
        return Icons.lock_clock_rounded;
      case PosSection.account:
        return Icons.manage_accounts_rounded;
      case PosSection.settings:
        return Icons.settings_rounded;
      case PosSection.terminals:
        return Icons.devices_rounded;
      case PosSection.stockManagement:
        return Icons.inventory_2_outlined;
      case PosSection.viewOrders:
        return Icons.layers_rounded;
      case PosSection.salesCommission:
        return Icons.percent_rounded;
    }
  }
}

/// Primary sections, listed in the sidebar's main column.
const List<PosSection> kSidebarPrimarySections = [
  PosSection.dashboard,
  PosSection.dineIn,
  PosSection.quickSale,
  PosSection.kitchenIn,
  PosSection.kitchenInT,
  PosSection.smartOrdering,
  PosSection.delivery,
];

/// Secondary sections, pinned to the bottom of the sidebar in a tinted group.
///
/// Barcode Scanner sits directly above Printers: both are hardware the till is
/// attached to, and they are set up together when a counter is first built.
/// Cash Drawer sits directly above Close Sale.
const List<PosSection> kSidebarBottomSections = [
  PosSection.barcodeScanner,
  PosSection.printers,
  PosSection.cashDrawer,
  PosSection.closeSale,
  PosSection.account,
];

/// Sections reachable only through the header's Settings dropdown.
///
/// [PosSection.terminals] is included here but gated in [AppHeader] to the
/// Primary Terminal only — Sub terminals never see it in the dropdown.
const List<PosSection> kHeaderSettingsSections = [
  PosSection.terminals,
  PosSection.cashShifts,
  PosSection.salesHistory,
  PosSection.offlineSalesHistory,
  PosSection.inventory,
  PosSection.categories,
  PosSection.reports,
  PosSection.analysis,
  PosSection.settings,
  PosSection.salesCommission,
  PosSection.stockManagement,
];
