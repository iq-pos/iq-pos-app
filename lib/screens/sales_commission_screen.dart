import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../services/sales_commission_service.dart';
import '../utils/currency.dart';
import '../utils/sales_commission_helpers.dart';
import '../widgets/sales_commission_shared.dart';
import '../widgets/staff_commission_pie_chart.dart';
import 'staff_commission_details_screen.dart';

/// Top-level Staff Sales Commission dashboard displayed in the right-side
/// content area beside the main sidebar. Switching into an individual staff
/// member renders [StaffCommissionDetailsScreen] inline inside the same pane.
class SalesCommissionScreen extends StatefulWidget {
  const SalesCommissionScreen({super.key});

  @override
  State<SalesCommissionScreen> createState() => _SalesCommissionScreenState();
}

class _SalesCommissionScreenState extends State<SalesCommissionScreen> {
  final TextEditingController _searchController = TextEditingController();

  CommissionDateFilter _selectedFilter = CommissionDateFilter.today;
  DateTimeRange? _customRange;
  StaffCommissionSummary? _selectedStaffForDetails;

  String _searchQuery = '';
  bool _isLoading = true;
  String? _errorMessage;
  int _loadGeneration = 0;
  double _totalCommissionAmount = 0.0;
  List<StaffCommissionSummary> _staffSummaries = <StaffCommissionSummary>[];

  @override
  void initState() {
    super.initState();
    _loadStaffSummary();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadStaffSummary() async {
    final generation = ++_loadGeneration;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final range = dateRangeForCommissionFilter(
      _selectedFilter,
      customRange: _customRange,
    );

    try {
      final result = await SalesCommissionService.instance.fetchStaffSummary(
        startDate: range.startDate,
        endDate: range.endDate,
      );
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _totalCommissionAmount = result.totalCommissionAmount;
        _staffSummaries = result.staff;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _isLoading = false;
        _errorMessage = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _handleFilterChanged(CommissionDateFilter next) async {
    if (next == CommissionDateFilter.customDate) {
      await _openCustomDatePicker();
      return;
    }

    setState(() {
      _selectedFilter = next;
    });
    _loadStaffSummary();
  }

  Future<void> _openCustomDatePicker() async {
    final activeRange = dateRangeForCommissionFilter(
      _selectedFilter,
      customRange: _customRange,
    );
    final picked = await showCommissionDateRangeDialog(
      context,
      currentRange: _customRange ??
          DateTimeRange(
            start: activeRange.startDate,
            end: activeRange.endDate,
          ),
    );
    if (!mounted || picked == null) return;
    setState(() {
      _selectedFilter = CommissionDateFilter.customDate;
      _customRange = picked;
    });
    _loadStaffSummary();
  }

  List<StaffCommissionSummary> get _filteredStaff {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _staffSummaries;
    return _staffSummaries
        .where(
          (s) =>
              s.username.toLowerCase().contains(q) ||
              s.role.toLowerCase().contains(q),
        )
        .toList(growable: false);
  }

  void _openStaffDetails(StaffCommissionSummary staff) {
    setState(() {
      _selectedStaffForDetails = staff;
    });
  }

  @override
  Widget build(BuildContext context) {
    final selectedStaff = _selectedStaffForDetails;
    if (selectedStaff != null) {
      return StaffCommissionDetailsScreen(
        key: ValueKey('staff_details_${selectedStaff.userId}'),
        staff: selectedStaff,
        initialFilter: _selectedFilter,
        initialCustomRange: _customRange,
        onBack: () {
          setState(() {
            _selectedStaffForDetails = null;
          });
        },
      );
    }

    final filtered = _filteredStaff;
    final hasSearch = _searchQuery.trim().isNotEmpty;
    final totalOrders = filtered.fold<int>(0, (sum, s) => sum + s.orderCount);
    final displayedTotalCommission = hasSearch
        ? filtered.fold<double>(0.0, (sum, s) => sum + s.totalCommissionAmount)
        : _totalCommissionAmount;

    return Container(
      color: SalesCommissionColors.pageBg,
      width: double.infinity,
      height: double.infinity,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 960;
          final compact = constraints.maxWidth < 640;
          final horizontalPad = compact ? 14.0 : 24.0;

          return SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: horizontalPad,
              vertical: 20,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildHeader(constraints.maxWidth),
                const SizedBox(height: 18),
                _buildFiltersBar(constraints.maxWidth),
                const SizedBox(height: 16),
                if (_errorMessage != null) ...[
                  SalesCommissionErrorBanner(
                    message: _errorMessage!,
                    onRetry: _loadStaffSummary,
                  ),
                  const SizedBox(height: 14),
                ],
                _buildDashboardOverview(
                  maxWidth: constraints.maxWidth,
                  isWide: isWide,
                  filteredStaff: filtered,
                  displayedTotalCommission: displayedTotalCommission,
                  totalOrders: totalOrders,
                ),
                const SizedBox(height: 16),
                _buildStaffTableCard(filtered),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildHeader(double maxWidth) {
    final compact = maxWidth < 640;
    final titleSection = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: AppConstants.posGreen,
            borderRadius: BorderRadius.circular(11),
          ),
          alignment: Alignment.center,
          child: const Icon(
            Icons.groups_rounded,
            size: 22,
            color: Colors.white,
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Staff Sales Commission',
                style: GoogleFonts.inter(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: SalesCommissionColors.textPrimary,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              Text(
                'Track staff commission performance and review payouts.',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: SalesCommissionColors.textMuted,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      ],
    );

    final refreshButton = SizedBox(
      height: 42,
      child: OutlinedButton.icon(
        onPressed: _isLoading ? null : _loadStaffSummary,
        icon: const Icon(Icons.refresh_rounded, size: 17),
        label: Text(
          'Refresh',
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppConstants.posGreenDark,
          backgroundColor: AppConstants.posGreenLight,
          side: const BorderSide(color: AppConstants.posGreenBorder),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
    );

    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          titleSection,
          const SizedBox(height: 12),
          refreshButton,
        ],
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: titleSection),
        const SizedBox(width: 16),
        refreshButton,
      ],
    );
  }

  Widget _buildFiltersBar(double maxWidth) {
    final searchWidth = math.min(280.0, math.max(200.0, maxWidth - 28));

    final searchBox = SizedBox(
      width: searchWidth,
      height: 44,
      child: TextField(
        controller: _searchController,
        onChanged: (value) => setState(() => _searchQuery = value),
        style: GoogleFonts.inter(
          fontSize: 13,
          color: SalesCommissionColors.textPrimary,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        decoration: InputDecoration(
          hintText: 'Search staff by name or role...',
          hintStyle: GoogleFonts.inter(
            fontSize: 12.5,
            color: SalesCommissionColors.textMuted,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          prefixIcon: const Icon(
            Icons.search_rounded,
            size: 18,
            color: SalesCommissionColors.textMuted,
          ),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close_rounded, size: 17),
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _searchQuery = '');
                  },
                )
              : null,
          filled: true,
          fillColor: SalesCommissionColors.cardBg,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 10,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppConstants.posBorderMedium),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(
              color: AppConstants.posGreen,
              width: 1.4,
            ),
          ),
        ),
      ),
    );

    final filterControls = SalesCommissionFilterControls(
      selectedFilter: _selectedFilter,
      customRange: _customRange,
      onFilterChanged: _handleFilterChanged,
      onOpenCustomDatePicker: _openCustomDatePicker,
      onRefresh: _loadStaffSummary,
      isLoading: _isLoading,
      showRefreshButton: false,
    );

    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 10,
      children: [
        filterControls,
        searchBox,
      ],
    );
  }

  Widget _buildDashboardOverview({
    required double maxWidth,
    required bool isWide,
    required List<StaffCommissionSummary> filteredStaff,
    required double displayedTotalCommission,
    required int totalOrders,
  }) {
    final cards = <Widget>[
      _DashboardKpiCard(
        icon: Icons.payments_outlined,
        label: 'Total Commission Earned',
        value: formatCurrency(displayedTotalCommission),
        caption: 'Combined payout',
      ),
      _DashboardKpiCard(
        icon: Icons.groups_outlined,
        label: 'Staff Commission',
        value: '${filteredStaff.length}',
        caption: filteredStaff.length == 1
            ? '1 Active staff'
            : '${filteredStaff.length} Active staff',
      ),
      _DashboardKpiCard(
        icon: Icons.receipt_long_outlined,
        label: 'Commission Orders',
        value: '$totalOrders',
        caption: 'Eligible orders',
      ),
    ];

    final canRowCards = maxWidth >= 560;
    final Widget summaryCardsGroup = canRowCards
        ? IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: cards[0]),
                const SizedBox(width: 12),
                Expanded(child: cards[1]),
                const SizedBox(width: 12),
                Expanded(child: cards[2]),
              ],
            ),
          )
        : Column(
            children: [
              cards[0],
              const SizedBox(height: 10),
              cards[1],
              const SizedBox(height: 10),
              cards[2],
            ],
          );

    final pieChartCard = _buildPieChartCard(filteredStaff);

    if (!isWide) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          summaryCardsGroup,
          const SizedBox(height: 14),
          pieChartCard,
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: 12, child: summaryCardsGroup),
        const SizedBox(width: 14),
        Expanded(flex: 10, child: pieChartCard),
      ],
    );
  }

  Widget _buildPieChartCard(List<StaffCommissionSummary> filteredStaff) {
    final slices = buildStaffCommissionPieSlices(filteredStaff);
    final periodLabel = formatCommissionFilterShortLabel(
      _selectedFilter,
      customRange: _customRange,
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: SalesCommissionColors.cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(9),
                ),
                alignment: Alignment.center,
                child: const Icon(
                  Icons.pie_chart_outline_rounded,
                  size: 19,
                  color: AppConstants.posGreen,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Staff Commission Breakdown',
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: SalesCommissionColors.textPrimary,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      'Individual staff contribution ($periodLabel).',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: SalesCommissionColors.textMuted,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_isLoading && _staffSummaries.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(
                child: CircularProgressIndicator(color: AppConstants.posGreen),
              ),
            )
          else
            StaffCommissionPieChart(
              slices: slices,
              pieDiameter: 142,
              emptyMessage:
                  'No staff commission contributions for $periodLabel.',
            ),
        ],
      ),
    );
  }

  Widget _buildStaffTableCard(List<StaffCommissionSummary> staffList) {
    final periodLabel = formatCommissionFilterShortLabel(
      _selectedFilter,
      customRange: _customRange,
    );

    return Container(
      decoration: BoxDecoration(
        color: SalesCommissionColors.cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
              decoration: const BoxDecoration(
                color: SalesCommissionColors.cardBg,
                border: Border(
                  bottom: BorderSide(color: SalesCommissionColors.rowDivider),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.badge_outlined,
                      size: 18,
                      color: AppConstants.posGreen,
                    ),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Staff Commission Summary',
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: SalesCommissionColors.textPrimary,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          'Click View Details on any staff row to inspect order breakdowns ($periodLabel).',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            color: SalesCommissionColors.textMuted,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_isLoading && _staffSummaries.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Center(
                  child: CircularProgressIndicator(
                    color: AppConstants.posGreen,
                  ),
                ),
              )
            else if (staffList.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 40,
                  horizontal: 20,
                ),
                child: Column(
                  children: [
                    Icon(
                      Icons.people_outline_rounded,
                      size: 38,
                      color: SalesCommissionColors.textMuted
                          .withValues(alpha: 0.6),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _searchQuery.trim().isNotEmpty
                          ? 'No staff members matched "$_searchQuery".'
                          : 'No sales commission records found for this date range.',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: SalesCommissionColors.textMuted,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              )
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  final tableWidth = math.max(constraints.maxWidth, 820.0);
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: tableWidth,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildTableHeader(),
                          for (var i = 0; i < staffList.length; i++)
                            _buildStaffRow(
                              staffList[i],
                              isLast: i == staffList.length - 1,
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTableHeader() {
    final headerStyle = GoogleFonts.inter(
      fontSize: 12.5,
      fontWeight: FontWeight.w700,
      color: SalesCommissionColors.textPrimary,
    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']);

    return Container(
      color: AppConstants.posGreenLight,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
      child: Row(
        children: [
          Expanded(flex: 3, child: Text('Staff Member', style: headerStyle)),
          Expanded(flex: 2, child: Text('Role', style: headerStyle)),
          Expanded(flex: 1, child: Text('Orders', style: headerStyle)),
          Expanded(flex: 2, child: Text('Rule Breakdown', style: headerStyle)),
          Expanded(
            flex: 2,
            child: Text('Commission Earned', style: headerStyle),
          ),
          SizedBox(
            width: 135,
            child: Align(
              alignment: Alignment.centerRight,
              child: Text('Action', style: headerStyle),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStaffRow(StaffCommissionSummary staff, {required bool isLast}) {
    final initial = staff.username.trim().isNotEmpty
        ? staff.username.trim()[0].toUpperCase()
        : '?';
    final rateLabel = staff.salesCommissionPercentage != null
        ? 'Rate: ${staff.salesCommissionPercentage!.toStringAsFixed(2)}%'
        : 'Rule-based';

    return Container(
      decoration: BoxDecoration(
        color: SalesCommissionColors.cardBg,
        border: isLast
            ? null
            : const Border(
                bottom: BorderSide(color: SalesCommissionColors.rowDivider),
              ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: const BoxDecoration(
                    color: AppConstants.posGreenLight,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    initial,
                    style: GoogleFonts.inter(
                      color: AppConstants.posGreenDark,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        staff.username,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: SalesCommissionColors.textPrimary,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$rateLabel • ${staff.status}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          color: SalesCommissionColors.textMuted,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Align(
              alignment: Alignment.centerLeft,
              child: SalesCommissionRoleBadge(role: staff.role),
            ),
          ),
          Expanded(
            flex: 1,
            child: Text(
              '${staff.orderCount}',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: SalesCommissionColors.textPrimary,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          Expanded(
            flex: 2,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Product: ${formatCurrency(staff.productBasedCommissionEarned)}',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: SalesCommissionColors.textPrimary,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 2),
                Text(
                  'Fixed: ${formatCurrency(staff.fixedAmountCommissionEarned)} • %: ${formatCurrency(staff.percentageBasedCommissionEarned)}',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: SalesCommissionColors.textMuted,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 2,
            child: Text(
              formatCurrency(staff.totalCommissionAmount),
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppConstants.posGreenDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          SizedBox(
            width: 135,
            child: Align(
              alignment: Alignment.centerRight,
              child: SalesCommissionSecondaryButton(
                label: 'View Details',
                icon: Icons.visibility_outlined,
                onPressed: () => _openStaffDetails(staff),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DashboardKpiCard extends StatelessWidget {
  const _DashboardKpiCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.caption,
  });

  final IconData icon;
  final String label;
  final String value;
  final String caption;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 140),
      padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
      decoration: BoxDecoration(
        color: SalesCommissionColors.cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(9),
                ),
                alignment: Alignment.center,
                child: Icon(
                  icon,
                  size: 18,
                  color: AppConstants.posGreen,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: SalesCommissionColors.textPrimary,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: GoogleFonts.inter(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posGreenDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                caption,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: SalesCommissionColors.textMuted,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
