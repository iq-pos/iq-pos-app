import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../services/sales_commission_service.dart';
import '../utils/currency.dart';
import '../utils/sales_commission_helpers.dart';
import '../widgets/sales_commission_chart.dart';
import '../widgets/sales_commission_shared.dart';

/// Specific Staff Sales Commission view rendered inside the right-side content
/// area next to the main sidebar. Displays staff summary cards, Staff Orders
/// table (with a View popup per order), Last 7 Days trend chart, and Order Type
/// breakdown using Printer-Settings-consistent typography.
class StaffCommissionDetailsScreen extends StatefulWidget {
  const StaffCommissionDetailsScreen({
    super.key,
    required this.staff,
    this.initialFilter = CommissionDateFilter.today,
    this.initialCustomRange,
    this.onBack,
  });

  final StaffCommissionSummary staff;
  final CommissionDateFilter initialFilter;
  final DateTimeRange? initialCustomRange;
  final VoidCallback? onBack;

  @override
  State<StaffCommissionDetailsScreen> createState() =>
      _StaffCommissionDetailsScreenState();
}

class _StaffCommissionDetailsScreenState
    extends State<StaffCommissionDetailsScreen> {
  late CommissionDateFilter _selectedFilter;
  DateTimeRange? _customRange;

  bool _isLoading = true;
  String? _errorMessage;
  int _loadGeneration = 0;

  StaffCommissionDetailsResult? _details;
  List<StaffOrderCommissionGroup> _groupedOrders =
      <StaffOrderCommissionGroup>[];
  List<CommissionChartPoint> _last7DaysPoints = <CommissionChartPoint>[];

  @override
  void initState() {
    super.initState();
    _selectedFilter = widget.initialFilter;
    _customRange = widget.initialCustomRange;
    _loadDetails();
  }

  @override
  void didUpdateWidget(covariant StaffCommissionDetailsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.staff.userId != widget.staff.userId) {
      _selectedFilter = widget.initialFilter;
      _customRange = widget.initialCustomRange;
      _details = null;
      _groupedOrders = const <StaffOrderCommissionGroup>[];
      _last7DaysPoints = const <CommissionChartPoint>[];
      _loadDetails();
    }
  }

  Future<void> _loadDetails() async {
    final generation = ++_loadGeneration;
    final targetUserId = widget.staff.userId;

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    final now = DateTime.now();
    final range = dateRangeForCommissionFilter(
      _selectedFilter,
      now: now,
      customRange: _customRange,
    );
    final chartEnd = range.endDate;
    final chartStart = DateTime(chartEnd.year, chartEnd.month, chartEnd.day)
        .subtract(const Duration(days: 6));

    final covers7DaysAlready = !range.startDate.isAfter(chartStart);

    try {
      final detailsFuture = SalesCommissionService.instance.fetchStaffDetails(
        targetUserId,
        startDate: range.startDate,
        endDate: range.endDate,
      );

      final Future<StaffCommissionDetailsResult?> sevenDayFuture =
          covers7DaysAlready
              ? Future<StaffCommissionDetailsResult?>.value(null)
              : SalesCommissionService.instance
                  .fetchStaffDetails(
                    targetUserId,
                    startDate: chartStart,
                    endDate: chartEnd,
                  )
                  .then<StaffCommissionDetailsResult?>((v) => v)
                  .catchError((_) => null);

      final details = await detailsFuture;
      final sevenDayDetails = await sevenDayFuture;

      if (!mounted ||
          generation != _loadGeneration ||
          widget.staff.userId != targetUserId ||
          details.staff.userId != targetUserId) {
        return;
      }

      final grouped = groupCommissionEntriesByOrder(details.entries);
      final chartSourceEntries = (sevenDayDetails != null &&
              sevenDayDetails.staff.userId == targetUserId)
          ? sevenDayDetails.entries
          : details.entries;
      final points = buildLast7DaysCommissionPoints(
        chartSourceEntries,
        endDate: chartEnd,
      );

      setState(() {
        _details = details;
        _groupedOrders = grouped;
        _last7DaysPoints = points;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted ||
          generation != _loadGeneration ||
          widget.staff.userId != targetUserId) {
        return;
      }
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
    _loadDetails();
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
    _loadDetails();
  }

  void _handleBack() {
    if (widget.onBack != null) {
      widget.onBack!();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  Future<void> _showOrderCommissionPopup({
    required StaffCommissionSummary staff,
    required StaffOrderCommissionGroup order,
  }) async {
    // Scope verification guard: display details only when bound to the same staff.
    if (staff.userId != widget.staff.userId) return;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => _StaffOrderCommissionDialog(
        staff: staff,
        order: order,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final staff = (_details != null &&
            _details!.staff.userId == widget.staff.userId)
        ? _details!.staff
        : widget.staff;
    final details = (_details != null &&
            _details!.staff.userId == widget.staff.userId)
        ? _details
        : null;

    final productEarned =
        details?.productBasedCommissionEarned ??
            widget.staff.productBasedCommissionEarned;
    final fixedEarned =
        details?.fixedAmountCommissionEarned ??
            widget.staff.fixedAmountCommissionEarned;
    final percentageEarned =
        details?.percentageBasedCommissionEarned ??
            widget.staff.percentageBasedCommissionEarned;
    final totalEarned =
        details?.totalCommissionEarned ?? widget.staff.totalCommissionAmount;

    final breakdown = computeOrderTypeBreakdown(
      details?.entries ?? const <CommissionLedgerEntry>[],
      authoritativeTotal: details?.totalCommissionEarned ?? totalEarned,
    );

    final periodLabel = formatCommissionFilterShortLabel(
      _selectedFilter,
      customRange: _customRange,
    );

    return Material(
      color: SalesCommissionColors.pageBg,
      child: LayoutBuilder(
        builder: (context, constraints) {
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
                _buildPageHeader(constraints.maxWidth),
                const SizedBox(height: 16),
                if (_errorMessage != null) ...[
                  SalesCommissionErrorBanner(
                    message: _errorMessage!,
                    onRetry: _loadDetails,
                  ),
                  const SizedBox(height: 14),
                ],
                Container(
                  padding: EdgeInsets.all(compact ? 14 : 18),
                  decoration: BoxDecoration(
                    color: SalesCommissionColors.cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppConstants.posBorderMedium),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildStaffHeader(staff, constraints.maxWidth),
                      const SizedBox(height: 14),
                      _buildSummaryGrid(
                        maxWidth: constraints.maxWidth,
                        productEarned: productEarned,
                        fixedEarned: fixedEarned,
                        percentageEarned: percentageEarned,
                        totalEarned: totalEarned,
                      ),
                      const SizedBox(height: 16),
                      _buildOrdersSectionCard(
                        staff: staff,
                        periodLabel: periodLabel,
                        totalEarned: totalEarned,
                      ),
                      const SizedBox(height: 16),
                      _buildBottomGrid(
                        maxWidth: constraints.maxWidth,
                        periodLabel: periodLabel,
                        breakdown: breakdown,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildPageHeader(double maxWidth) {
    final compact = maxWidth < 860;

    final titleSection = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        InkWell(
          onTap: _handleBack,
          borderRadius: BorderRadius.circular(10),
          child: Tooltip(
            message: 'Back to Staff Sales Commission',
            child: Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppConstants.posBorderMedium),
              ),
              child: const Icon(
                Icons.arrow_back_rounded,
                size: 20,
                color: AppConstants.posGreenDark,
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: AppConstants.posGreenLight,
            borderRadius: BorderRadius.circular(11),
            border: Border.all(color: AppConstants.posGreenBorder),
          ),
          alignment: Alignment.center,
          child: const Icon(
            Icons.groups_rounded,
            size: 21,
            color: AppConstants.posGreen,
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Staff Sales Commission',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              Text(
                'Review staff earnings, order commissions, and breakdown details.',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      ],
    );

    final filterControls = SalesCommissionFilterControls(
      selectedFilter: _selectedFilter,
      customRange: _customRange,
      onFilterChanged: _handleFilterChanged,
      onOpenCustomDatePicker: _openCustomDatePicker,
      onRefresh: _loadDetails,
      isLoading: _isLoading,
    );

    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          titleSection,
          const SizedBox(height: 12),
          filterControls,
        ],
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: titleSection),
        const SizedBox(width: 14),
        filterControls,
      ],
    );
  }

  Widget _buildStaffHeader(StaffCommissionSummary staff, double maxWidth) {
    final compact = maxWidth < 640;
    final bannerDateText = formatCommissionBannerDateLabel(
      _selectedFilter,
      customRange: _customRange,
    );

    final profileBlock = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: const BoxDecoration(
            color: Color(0xFFD1FAD9),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: const Icon(
            Icons.person_outline_rounded,
            size: 22,
            color: AppConstants.posGreen,
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                staff.username,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 3),
              SalesCommissionRoleBadge(
                role: staff.role,
                showBorder: true,
              ),
            ],
          ),
        ),
      ],
    );

    final dateButton = InkWell(
      onTap: _openCustomDatePicker,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.calendar_today_outlined,
              size: 15,
              color: AppConstants.posTextDark,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                bannerDateText,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
            const SizedBox(width: 4),
            const Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: AppConstants.posTextDark,
            ),
          ],
        ),
      ),
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: SalesCommissionColors.greenCardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppConstants.posGreenBorder),
      ),
      child: compact
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                profileBlock,
                const SizedBox(height: 8),
                dateButton,
              ],
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(child: profileBlock),
                const SizedBox(width: 12),
                dateButton,
              ],
            ),
    );
  }

  Widget _buildSummaryGrid({
    required double maxWidth,
    required double productEarned,
    required double fixedEarned,
    required double percentageEarned,
    required double totalEarned,
  }) {
    final cards = [
      _DetailKpiCard(
        label: 'Product-based Commission Earned',
        value: formatCurrency(productEarned),
        backgroundColor: SalesCommissionColors.blueBg,
        borderColor: SalesCommissionColors.blueBorder,
        textColor: SalesCommissionColors.blueText,
      ),
      _DetailKpiCard(
        label: 'Fixed Amount Commission Earned',
        value: formatCurrency(fixedEarned),
        backgroundColor: SalesCommissionColors.orangeBg,
        borderColor: SalesCommissionColors.orangeBorder,
        textColor: SalesCommissionColors.orangeText,
      ),
      _DetailKpiCard(
        label: 'Percentage-based Commission Earned',
        value: formatCurrency(percentageEarned),
        backgroundColor: SalesCommissionColors.purpleBg,
        borderColor: SalesCommissionColors.purpleBorder,
        textColor: SalesCommissionColors.purpleText,
      ),
      _DetailKpiCard(
        label: 'Total Commission Earned',
        value: formatCurrency(totalEarned),
        backgroundColor: SalesCommissionColors.greenCardBg,
        borderColor: AppConstants.posGreenBorder,
        textColor: AppConstants.posGreenDark,
      ),
    ];

    if (maxWidth >= 900) {
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              Expanded(child: cards[i]),
              if (i != cards.length - 1) const SizedBox(width: 12),
            ],
          ],
        ),
      );
    }

    if (maxWidth >= 540) {
      return Column(
        children: [
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: cards[0]),
                const SizedBox(width: 12),
                Expanded(child: cards[1]),
              ],
            ),
          ),
          const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: cards[2]),
                const SizedBox(width: 12),
                Expanded(child: cards[3]),
              ],
            ),
          ),
        ],
      );
    }

    return Column(
      children: [
        for (var i = 0; i < cards.length; i++) ...[
          SizedBox(width: double.infinity, child: cards[i]),
          if (i != cards.length - 1) const SizedBox(height: 10),
        ],
      ],
    );
  }

  Widget _buildOrdersSectionCard({
    required StaffCommissionSummary staff,
    required String periodLabel,
    required double totalEarned,
  }) {
    return _SectionCard(
      icon: Icons.list_alt_rounded,
      title: 'Staff Orders ($periodLabel)',
      subtitle: 'Select View on an order to inspect commission details in a popup.',
      child: _isLoading && _details == null
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: Center(
                child: CircularProgressIndicator(color: AppConstants.posGreen),
              ),
            )
          : _groupedOrders.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 28,
                    horizontal: 16,
                  ),
                  child: Center(
                    child: Text(
                      'No commissioned orders found for this period.',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: AppConstants.posTextMedium,
                        fontWeight: FontWeight.w500,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final tableWidth = math.max(constraints.maxWidth, 640.0);
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: tableWidth,
                        child: Column(
                          children: [
                            Table(
                              columnWidths: const {
                                0: FlexColumnWidth(1.2),
                                1: FlexColumnWidth(1.2),
                                2: FlexColumnWidth(1.3),
                                3: FlexColumnWidth(1.4),
                                4: FlexColumnWidth(1.1),
                              },
                              border: const TableBorder(
                                horizontalInside: BorderSide(
                                  color: SalesCommissionColors.cellBorder,
                                ),
                                verticalInside: BorderSide(
                                  color: SalesCommissionColors.cellBorder,
                                ),
                              ),
                              defaultVerticalAlignment:
                                  TableCellVerticalAlignment.middle,
                              children: [
                                TableRow(
                                  decoration: const BoxDecoration(
                                    color: AppConstants.posGreenLight,
                                  ),
                                  children: [
                                    _headerCell('Order No'),
                                    _headerCell('Order Type'),
                                    _headerCell('Product Value'),
                                    _headerCell('Commission Amount'),
                                    _headerCell('Action'),
                                  ],
                                ),
                                for (final order in _groupedOrders)
                                  TableRow(
                                    decoration: const BoxDecoration(
                                      color: SalesCommissionColors.cardBg,
                                    ),
                                    children: [
                                      _bodyCell(order.displayOrderNumber),
                                      _bodyCell(order.orderTypeLabel),
                                      _bodyCell(
                                        formatCurrency(order.productValue),
                                      ),
                                      _bodyCell(
                                        formatCurrency(order.commissionAmount),
                                        isBoldGreen: true,
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 8,
                                        ),
                                        child: Center(
                                          child:
                                              SalesCommissionSecondaryButton(
                                            label: 'View',
                                            icon: Icons.visibility_outlined,
                                            onPressed: () =>
                                                _showOrderCommissionPopup(
                                              staff: staff,
                                              order: order,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                            Container(
                              decoration: const BoxDecoration(
                                color: AppConstants.posGreenLight,
                                border: Border(
                                  top: BorderSide(
                                    color: AppConstants.posGreenBorder,
                                  ),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    flex: 37,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                      child: Text(
                                        'Total Commission',
                                        style: GoogleFonts.inter(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          color: AppConstants.posTextDark,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    flex: 14,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                      child: Text(
                                        formatCurrency(totalEarned),
                                        textAlign: TextAlign.center,
                                        style: GoogleFonts.inter(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w800,
                                          color: AppConstants.posGreenDark,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ),
                                  ),
                                  const Expanded(
                                    flex: 11,
                                    child: SizedBox.shrink(),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }

  Widget _headerCell(String label) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: AppConstants.posGreenBorder),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: GoogleFonts.inter(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: AppConstants.posTextDark,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  Widget _bodyCell(String text, {bool isBoldGreen = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: GoogleFonts.inter(
          fontSize: 13,
          fontWeight: isBoldGreen ? FontWeight.w700 : FontWeight.w500,
          color: isBoldGreen
              ? AppConstants.posGreenDark
              : AppConstants.posTextDark,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  Widget _buildBottomGrid({
    required double maxWidth,
    required String periodLabel,
    required OrderTypeCommissionBreakdown breakdown,
  }) {
    final chartCard = _buildLast7DaysChartCard();
    final orderTypeCard = _buildOrderTypeCard(
      periodLabel: periodLabel,
      breakdown: breakdown,
    );

    if (maxWidth >= 900) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 18, child: chartCard),
          const SizedBox(width: 14),
          Expanded(flex: 11, child: orderTypeCard),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        chartCard,
        const SizedBox(height: 14),
        orderTypeCard,
      ],
    );
  }

  Widget _buildLast7DaysChartCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: SalesCommissionColors.cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.bar_chart_rounded,
                    size: 20,
                    color: AppConstants.posGreen,
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Staff Commission Overview (Last 7 Days)',
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
              ),
              const SalesCommissionChartLegend(
                primaryLabel: 'Commission Amount',
                secondaryLabel: 'Commission %',
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 185,
            child: SalesCommissionComboChart(
              points: _last7DaysPoints,
              height: 185,
              emptyMessage: 'No commission activity in the last 7 days',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrderTypeCard({
    required String periodLabel,
    required OrderTypeCommissionBreakdown breakdown,
  }) {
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
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(
                        color: SalesCommissionColors.cellBorder,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.donut_large_rounded,
                        size: 20,
                        color: AppConstants.posGreen,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Orders by Order Type ($periodLabel)',
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                ),
                _OrderTypeRow(
                  icon: Icons.ramen_dining_outlined,
                  label: 'Dine-In',
                  amount: breakdown.dineInAmount,
                ),
                _OrderTypeRow(
                  icon: Icons.point_of_sale_outlined,
                  label: 'Quick Sale',
                  amount: breakdown.quickSaleAmount,
                ),
                for (final extra in breakdown.otherTypes)
                  _OrderTypeRow(
                    icon: Icons.shopping_bag_outlined,
                    label: extra.label,
                    amount: extra.amount,
                  ),
              ],
            ),
            Container(
              color: AppConstants.posGreenLight,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Total Commission',
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        formatCurrency(breakdown.totalAmount),
                        style: GoogleFonts.inter(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Modal popup displaying a single staff member's order commission details
/// and itemized rule breakdown, strictly scoped to [staff] and [order].
class _StaffOrderCommissionDialog extends StatelessWidget {
  const _StaffOrderCommissionDialog({
    required this.staff,
    required this.order,
  });

  final StaffCommissionSummary staff;
  final StaffOrderCommissionGroup order;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 580),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppConstants.posGreenBorder),
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.receipt_long_rounded,
                      size: 19,
                      color: AppConstants.posGreen,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Order ${order.displayOrderNumber} – Staff Commission Details',
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              staff.username,
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posGreenDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            SalesCommissionRoleBadge(
                              role: staff.role,
                              showBorder: true,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close commission popup',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 20,
                      color: AppConstants.posTextMedium,
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFFF1F5F9),
                      padding: const EdgeInsets.all(6),
                      minimumSize: const Size(32, 32),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                decoration: BoxDecoration(
                  color: SalesCommissionColors.greenCardBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppConstants.posGreenBorder),
                ),
                child: IntrinsicHeight(
                  child: Row(
                    children: [
                      Expanded(
                        child: _PopupMetricCell(
                          label: 'Order Type',
                          value: order.orderTypeLabel,
                        ),
                      ),
                      const VerticalDivider(
                        width: 1,
                        thickness: 1,
                        color: AppConstants.posGreenBorder,
                      ),
                      Expanded(
                        child: _PopupMetricCell(
                          label: 'Product Value',
                          value: formatCurrency(order.productValue),
                        ),
                      ),
                      const VerticalDivider(
                        width: 1,
                        thickness: 1,
                        color: AppConstants.posGreenBorder,
                      ),
                      Expanded(
                        child: _PopupMetricCell(
                          label: 'Commission Amount',
                          value: formatCurrency(order.commissionAmount),
                          highlightGreen: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Commission Breakdown (${order.entries.length} ${order.entries.length == 1 ? 'rule' : 'rules'})',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppConstants.posBorderMedium),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(11),
                    child: order.entries.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              'No rule breakdown items available.',
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          )
                        : SingleChildScrollView(
                            child: Table(
                              columnWidths: const {
                                0: FlexColumnWidth(2.3),
                                1: FlexColumnWidth(1.5),
                                2: FlexColumnWidth(1.0),
                              },
                              border: const TableBorder(
                                horizontalInside: BorderSide(
                                  color: SalesCommissionColors.cellBorder,
                                ),
                                verticalInside: BorderSide(
                                  color: SalesCommissionColors.cellBorder,
                                ),
                              ),
                              defaultVerticalAlignment:
                                  TableCellVerticalAlignment.middle,
                              children: [
                                TableRow(
                                  decoration: const BoxDecoration(
                                    color: AppConstants.posGreenLight,
                                  ),
                                  children: [
                                    _breakdownHeaderCell(
                                      'Item / Source',
                                      align: TextAlign.left,
                                    ),
                                    _breakdownHeaderCell(
                                      'Commission Name',
                                      align: TextAlign.left,
                                    ),
                                    _breakdownHeaderCell(
                                      'Amount',
                                      align: TextAlign.right,
                                    ),
                                  ],
                                ),
                                for (final entry in order.entries)
                                  _buildBreakdownRow(entry),
                              ],
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppConstants.posGreen,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      textStyle: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _breakdownHeaderCell(String label, {required TextAlign align}) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: AppConstants.posGreenBorder),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Text(
        label,
        textAlign: align,
        style: GoogleFonts.inter(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: AppConstants.posTextDark,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  TableRow _buildBreakdownRow(CommissionLedgerEntry entry) {
    final itemSource = resolveCommissionItemSource(entry);
    final commissionName = resolveCommissionDisplayName(entry);
    final typeLabel = entry.commissionType.toLowerCase().contains('fixed')
        ? 'Fixed (${formatCurrency(entry.configuredValue)})'
        : '${entry.configuredValue.toStringAsFixed(2)}%';

    return TableRow(
      decoration: const BoxDecoration(color: Colors.white),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                itemSource,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 3),
              Text(
                'Rule: $typeLabel • Eligible: ${formatCurrency(entry.eligibleAmount)}',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Text(
            commissionName,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Align(
            alignment: Alignment.centerRight,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                formatCurrency(entry.commissionAmount),
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posGreen,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _PopupMetricCell extends StatelessWidget {
  const _PopupMetricCell({
    required this.label,
    required this.value,
    this.highlightGreen = false,
  });

  final String label;
  final String value;
  final bool highlightGreen;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: highlightGreen
                    ? AppConstants.posGreenDark
                    : AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailKpiCard extends StatelessWidget {
  const _DetailKpiCard({
    required this.label,
    required this.value,
    required this.backgroundColor,
    required this.borderColor,
    required this.textColor,
  });

  final String label;
  final String value;
  final Color backgroundColor;
  final Color borderColor;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: textColor,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: GoogleFonts.inter(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: textColor,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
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
              padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
              decoration: const BoxDecoration(
                color: SalesCommissionColors.cardBg,
                border: Border(
                  bottom: BorderSide(color: AppConstants.posGreenBorder),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    alignment: Alignment.center,
                    child: Icon(icon, size: 18, color: AppConstants.posGreen),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          subtitle,
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            child,
          ],
        ),
      ),
    );
  }
}

class _OrderTypeRow extends StatelessWidget {
  const _OrderTypeRow({
    required this.icon,
    required this.label,
    required this.amount,
  });

  final IconData icon;
  final String label;
  final double amount;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: SalesCommissionColors.cellBorder),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 19,
                  color: AppConstants.posGreen,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                formatCurrency(amount),
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posGreen,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
