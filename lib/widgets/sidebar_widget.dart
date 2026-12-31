import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../constants/pos_sections.dart';
import '../services/cash_float_service.dart';

/// Persistent left-side navigation sidebar for the POS app.
///
/// Carries only the primary sections plus a pinned secondary group at the
/// bottom — Sales History, Inventory, Category, Analysis, Settings and Logout
/// live in the fixed header instead.
///
/// Every section renders as its own white card: green icon, black label, and a
/// green border plus light green fill once selected.
class SidebarWidget extends StatelessWidget {
  final PosSection selectedSection;
  final bool isListView;

  /// Main scrolling column of sections.
  final List<PosSection> primarySections;

  /// Pinned group at the bottom, set apart by a divider.
  final List<PosSection> bottomSections;

  final ValueChanged<PosSection> onSectionSelected;
  final VoidCallback onToggleToList;
  final VoidCallback onToggleToGrid;

  const SidebarWidget({
    super.key,
    required this.selectedSection,
    required this.isListView,
    required this.primarySections,
    required this.bottomSections,
    required this.onSectionSelected,
    required this.onToggleToList,
    required this.onToggleToGrid,
  });

  /// Single source of truth for the card transition, shared by every animated
  /// piece of the rail so hover, selection and collapse stay in step.
  static const Duration _transition = Duration(milliseconds: 240);

  /// Gutter around the cards — also the gap between them, so the rhythm stays
  /// even on every edge.
  static const double _gutter = 10;

  /// Tighter than the left, but enough to keep the cards off the content area.
  static const double _rightGutter = 6;

  static const EdgeInsets _railInsets =
      EdgeInsets.only(left: _gutter, right: _rightGutter);

  /// Expanded width shrinks a little on short-width displays so the cards keep
  /// their padding instead of squeezing the labels.
  double _railWidth(BuildContext context) {
    if (!isListView) return 76;
    final screenWidth = MediaQuery.sizeOf(context).width;
    if (screenWidth < 1100) return 196;
    return 224;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeInOut,
      width: _railWidth(context),
      decoration: BoxDecoration(
        // Tinted rail so the white cards read as individual surfaces.
        color: AppConstants.posBackground,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.07),
            blurRadius: 14,
            offset: const Offset(3, 0),
          ),
        ],
      ),
      child: Column(
        children: [
          const SizedBox(height: 8),
          _buildHeader(context),
          const SizedBox(height: 4),
          Expanded(
            child: ListView(
              padding: _railInsets,
              children: [
                for (final section in primarySections)
                  _NavCard(
                    section: section,
                    isSelected: selectedSection == section,
                    isListView: isListView,
                    onTap: () => onSectionSelected(section),
                  ),
              ],
            ),
          ),
          if (bottomSections.isNotEmpty) _buildBottomGroup(),
          const SizedBox(height: 10),
        ],
      ),
    );
  }

  // ── Header ─────────────────────────────────────────

  Widget _buildHeader(BuildContext context) {
    return isListView ? _buildListHeader(context) : _buildIconHeader();
  }

  /// In list view, the Grid/List toggle stretches to full card width,
  /// with each icon occupying 50% of the available space.
  Widget _buildListHeader(BuildContext context) {
    return Padding(
      padding: _railInsets,
      child: _buildToggleCard(fullWidth: true),
    );
  }

  /// In icon/collapsed view, only the List icon is shown inside a nav card
  /// so the user has a single clear action: expand to list view.
  Widget _buildIconHeader() {
    return Padding(
      padding: _railInsets,
      child: _buildSingleToggleCard(
        icon: Icons.view_list_rounded,
        tooltip: 'List view',
        onTap: onToggleToList,
      ),
    );
  }

  /// Renders the Grid/List toggle as a nav-card styled container.
  ///
  /// When [fullWidth] is true (both list and icon modes) each icon section
  /// takes 50% of the available card width via two [Expanded] children.
  Widget _buildToggleCard({bool fullWidth = false}) {
    return AnimatedContainer(
      duration: _transition,
      curve: Curves.easeOutCubic,
      margin: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(
        color: AppConstants.posSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppConstants.posBorder,
          width: 2.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.045),
            blurRadius: 5,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: IntrinsicHeight(
        child: Row(
          mainAxisSize: fullWidth ? MainAxisSize.max : MainAxisSize.min,
          children: [
            Expanded(
              child: _toggleBtn(
                icon: Icons.grid_view_rounded,
                isActive: !isListView,
                tooltip: 'Icon view',
                onTap: onToggleToGrid,
              ),
            ),
            VerticalDivider(
              width: 1,
              thickness: 1,
              color: AppConstants.posBorderMedium,
            ),
            Expanded(
              child: _toggleBtn(
                icon: Icons.view_list_rounded,
                isActive: isListView,
                tooltip: 'List view',
                onTap: onToggleToList,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A single-icon card variant used in grid/icon mode — only the List icon
  /// is shown so the user has one obvious action: switch to list view.
  Widget _buildSingleToggleCard({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return AnimatedContainer(
      duration: _transition,
      curve: Curves.easeOutCubic,
      margin: const EdgeInsets.symmetric(vertical: 3),
      decoration: BoxDecoration(
        color: AppConstants.posSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppConstants.posBorder,
          width: 2.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.045),
            blurRadius: 5,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Tooltip(
        message: tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: onTap,
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Center(
                child: Icon(
                  icon,
                  size: 20,
                  color: AppConstants.posTextMedium,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _toggleBtn({
    required IconData icon,
    required bool isActive,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Center(
              child: Icon(
                icon,
                size: 20,
                color: isActive ? AppConstants.posGreen : const Color(0xFF9CA3AF),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Pinned bottom group ────────────────────────────

  /// Printers and Account — same cards as above, separated by a hairline so the
  /// grouping reads without breaking the card rhythm.
  Widget _buildBottomGroup() {
    return Padding(
      padding: _railInsets,
      child: Column(
        children: [
          const Divider(
            height: 14,
            thickness: 1,
            color: AppConstants.posBorderMedium,
          ),
          for (final section in bottomSections)
            if (section == PosSection.cashDrawer)
              _CashDrawerNavCard(
                isListView: isListView,
                onTap: () => onSectionSelected(section),
              )
            else
              _NavCard(
                section: section,
                isSelected: selectedSection == section,
                isListView: isListView,
                onTap: () => onSectionSelected(section),
              ),
        ],
      ),
    );
  }
}

/// One navigation entry drawn as a standalone card.
///
/// The icon stays green and the label stays black in every state — selection is
/// carried by the card's fill and border alone.
class _NavCard extends StatelessWidget {
  final PosSection section;
  final bool isSelected;
  final bool isListView;
  final VoidCallback onTap;

  const _NavCard({
    required this.section,
    required this.isSelected,
    required this.isListView,
    required this.onTap,
  });

  /// Held constant across states so swapping the border colour never nudges the
  /// card's contents — Flutter lays borders out inside the box.
  static const double _borderWidth = 2.5;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: isListView ? '' : section.title,
      waitDuration: const Duration(milliseconds: 400),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: onTap,
          child: AnimatedContainer(
            duration: SidebarWidget._transition,
            curve: Curves.easeOutCubic,
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: EdgeInsets.symmetric(
              horizontal: isListView ? 12 : 0,
              vertical: 8,
            ),
            decoration: BoxDecoration(
              color: isSelected
                  ? AppConstants.posGreenLight
                  : AppConstants.posSurface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isSelected
                    ? AppConstants.posGreen
                    : AppConstants.posBorder,
                width: _borderWidth,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.045),
                  blurRadius: 5,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: Row(
              mainAxisAlignment:
                  isListView ? MainAxisAlignment.start : MainAxisAlignment.center,
              children: [
                Icon(
                  section.icon,
                  size: 22,
                  color: AppConstants.posGreen,
                ),
                if (isListView) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      section.title,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight:
                            isSelected ? FontWeight.w700 : FontWeight.w600,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Cash Drawer action card in the bottom sidebar group showing live register
/// status and expected balance while opening the drawer overview menu on tap.
class _CashDrawerNavCard extends StatelessWidget {
  final bool isListView;
  final VoidCallback onTap;

  const _CashDrawerNavCard({
    required this.isListView,
    required this.onTap,
  });

  static const double _borderWidth = 2.5;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: CashFloatService.instance.isOpen,
      builder: (context, isOpen, _) {
        return Tooltip(
          message: isListView ? '' : PosSection.cashDrawer.title,
          waitDuration: const Duration(milliseconds: 400),
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onTap,
              child: AnimatedContainer(
                duration: SidebarWidget._transition,
                curve: Curves.easeOutCubic,
                margin: const EdgeInsets.symmetric(vertical: 3),
                padding: EdgeInsets.symmetric(
                  horizontal: isListView ? 12 : 0,
                  vertical: isListView ? 6 : 8,
                ),
                decoration: BoxDecoration(
                  color: AppConstants.posSurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppConstants.posBorder,
                    width: _borderWidth,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.045),
                      blurRadius: 5,
                      offset: const Offset(0, 1),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisAlignment: isListView
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.center,
                  children: [
                    Icon(
                      PosSection.cashDrawer.icon,
                      size: 22,
                      color: AppConstants.posGreen,
                    ),
                    if (isListView) ...[
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              PosSection.cashDrawer.title,
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 1),
                            Text(
                              isOpen ? 'Open' : 'Close',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isOpen
                                    ? AppConstants.posGreenDark
                                    : const Color(0xFFB45309),
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
