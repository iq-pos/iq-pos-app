import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/dashboard_model.dart';
import '../services/dashboard_service.dart';
import '../utils/api_error_helper.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/category_donut_chart.dart';
import '../widgets/product_image.dart';
import '../widgets/sales_line_chart.dart';


// ══════════════════════════════════════════════════════
//  DASHBOARD SCREEN
//  Summary cards, revenue analytics, top sellers and a
//  server-paginated recent-orders table — all live from
//  /api/dashboard/*.
// ══════════════════════════════════════════════════════

/// Loading / data / error for one independently-fetched section.
///
/// [data] survives a refetch so a reload dims the previous render instead of
/// flashing a skeleton, and a failed refresh never blanks good data.
class _Async<T> {
  final T? data;
  final String? error;
  final bool loading;

  const _Async({this.data, this.error, this.loading = false});

  const _Async.initial()
      : data = null,
        error = null,
        loading = true;

  _Async<T> toLoading() => _Async(data: data, loading: true);
  _Async<T> toData(T value) => _Async(data: value);
  _Async<T> toError(String message) => _Async(data: data, error: message);
}

class DashboardScreen extends StatefulWidget {
  /// Opens the Quick Sale screen from the Recent Orders header.
  final VoidCallback? onNewOrder;

  const DashboardScreen({super.key, this.onNewOrder});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  _Async<DashboardSummary> _summary = const _Async.initial();
  _Async<CategorySalesData> _categorySales = const _Async.initial();
  _Async<List<SalesTrendPoint>> _trend = const _Async.initial();
  _Async<List<TopProduct>> _topProducts = const _Async.initial();
  _Async<RecentOrdersPage> _orders = const _Async.initial();

  /// Chart granularity: last 7 days, or last 7 weeks.
  String _chartMode = 'daily';

  /// Top Selling shows 5 by default, 10 once expanded.
  int _topProductLimit = 5;

  int _ordersPage = 1;
  static const int _ordersPerPage = 10;

  // Breakpoints, shared by every responsive section on the page.
  // Measured against the content width, so a 1440px window minus the POS
  // sidebar and gutters still lands in the desktop band.
  static const double _bpDesktop = 1100;
  static const double _bpTablet = 820;
  static const double _bpMobile = 560;

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  // ── Data loading ──────────────────────────────────────────

  Future<void> _loadAll() async {
    await Future.wait([
      _loadSummary(),
      _loadCategorySales(),
      _loadTrend(),
      _loadTopProducts(),
      _loadOrders(page: _ordersPage),
    ]);
  }

  Future<void> _loadSummary() async {
    setState(() => _summary = _summary.toLoading());
    try {
      final result = await DashboardService.instance.getSummary();
      if (!mounted) return;
      setState(() => _summary = _summary.toData(result));
    } on DashboardException catch (e) {
      if (!mounted) return;
      ApiErrorToaster.showIfStandardFailure(context, message: e.message);
      setState(
        () => _summary = _summary.toError(
          ApiErrorHelper.sanitizeFailureMessage(e.message),
        ),
      );
    }
  }

  Future<void> _loadCategorySales() async {
    setState(() => _categorySales = _categorySales.toLoading());
    try {
      final result = await DashboardService.instance.getCategorySales();
      if (!mounted) return;
      setState(() => _categorySales = _categorySales.toData(result.toTopCategories(5)));
    } on DashboardException catch (e) {
      if (!mounted) return;
      ApiErrorToaster.showIfStandardFailure(context, message: e.message);
      setState(
        () => _categorySales = _categorySales.toError(
          ApiErrorHelper.sanitizeFailureMessage(e.message),
        ),
      );
    }
  }

  Future<void> _loadTrend() async {
    setState(() => _trend = _trend.toLoading());
    try {
      final result = await DashboardService.instance.getSalesTrend(mode: _chartMode, points: 7);
      if (!mounted) return;
      setState(() => _trend = _trend.toData(result));
    } on DashboardException catch (e) {
      if (!mounted) return;
      ApiErrorToaster.showIfStandardFailure(context, message: e.message);
      setState(
        () => _trend = _trend.toError(
          ApiErrorHelper.sanitizeFailureMessage(e.message),
        ),
      );
    }
  }


  Future<void> _loadTopProducts() async {
    setState(() => _topProducts = _topProducts.toLoading());
    try {
      final result = await DashboardService.instance.getTopProducts(limit: _topProductLimit);
      if (!mounted) return;
      setState(() => _topProducts = _topProducts.toData(result));
    } on DashboardException catch (e) {
      if (!mounted) return;
      ApiErrorToaster.showIfStandardFailure(context, message: e.message);
      setState(
        () => _topProducts = _topProducts.toError(
          ApiErrorHelper.sanitizeFailureMessage(e.message),
        ),
      );
    }
  }

  Future<void> _loadOrders({required int page}) async {
    setState(() {
      _ordersPage = page;
      _orders = _orders.toLoading();
    });
    try {
      final result = await DashboardService.instance.getRecentOrders(
        page: page,
        limit: _ordersPerPage,
      );
      if (!mounted) return;
      setState(() {
        _orders = _orders.toData(result);
        _ordersPage = result.pagination.page;
      });
    } on DashboardException catch (e) {
      if (!mounted) return;
      ApiErrorToaster.showIfStandardFailure(context, message: e.message);
      setState(
        () => _orders = _orders.toError(
          ApiErrorHelper.sanitizeFailureMessage(e.message),
        ),
      );
    }
  }

  void _setChartMode(String mode) {
    if (_chartMode == mode) return;
    setState(() => _chartMode = mode);
    _loadTrend();
  }

  void _toggleTopProductLimit() {
    setState(() => _topProductLimit = _topProductLimit == 5 ? 10 : 5);
    _loadTopProducts();
  }

  // ── Formatting ────────────────────────────────────────────

  static const List<String> _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _money(double value) {
    final fixed = value.toStringAsFixed(2);
    final parts = fixed.split('.');
    final withSeparators = parts[0].replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'),
      (m) => '${m[1]},',
    );
    return '₹$withSeparators.${parts[1]}';
  }

  String _count(int value) {
    return value.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'),
      (m) => '${m[1]},',
    );
  }

  String _percent(double value) {
    final sign = value > 0 ? '+' : '';
    return '$sign${value.toStringAsFixed(1)}%';
  }

  String _dateTime(String? raw) {
    if (raw == null || raw.isEmpty) return '—';
    try {
      final dt = DateTime.parse(raw).toLocal();
      final hh = dt.hour.toString().padLeft(2, '0');
      final mm = dt.minute.toString().padLeft(2, '0');
      return '${_months[dt.month - 1]} ${dt.day}, ${dt.year} • $hh:$mm';
    } catch (_) {
      return raw;
    }
  }

  String _todayLabel() {
    final now = DateTime.now();
    return '${_months[now.month - 1]} ${now.day}, ${now.year}';
  }

  // ── Build ─────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppConstants.posBackground,
      child: SafeArea(
        child: RefreshIndicator(
          color: AppConstants.posGreen,
          onRefresh: _loadAll,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final horizontalPad = width < _bpMobile ? 16.0 : 24.0;

              // Width actually available to the content, i.e. after the page
              // gutters — the summary tiles size themselves from it.
              final contentWidth = width - (horizontalPad * 2);

              return SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(horizontalPad, 20, horizontalPad, 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeader(contentWidth),
                    const SizedBox(height: 20),
                    _buildSummarySection(contentWidth),
                    const SizedBox(height: 20),
                    if (contentWidth >= _bpDesktop)
                      IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(flex: 7, child: _buildAnalyticsCard()),
                            const SizedBox(width: 20),
                            Expanded(flex: 3, child: _buildTopSellingCard()),
                          ],
                        ),
                      )
                    else ...[
                      _buildAnalyticsCard(),
                      const SizedBox(height: 20),
                      _buildTopSellingCard(),
                    ],
                    const SizedBox(height: 20),
                    _buildRecentOrdersCard(contentWidth),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  // ── 1. Header ─────────────────────────────────────────────

  Widget _buildHeader(double width) {
    final isCompact = width < _bpTablet;

    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Dashboard',
          style: GoogleFonts.inter(
            fontSize: isCompact ? 22 : 26,
            fontWeight: FontWeight.w800,
            color: AppConstants.posTextDark,
            letterSpacing: -0.5,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 3),
        Text(
          "Today's performance at a glance • ${_todayLabel()}",
          style: GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );

    final refreshButton = ElevatedButton.icon(
      onPressed: _loadAll,
      icon: const Icon(Icons.refresh_rounded, size: 18),
      label: Text(
        'Refresh',
        style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: AppConstants.posTextDark,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: AppConstants.posBorderMedium),
        ),
      ),
    );

    if (isCompact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          titleBlock,
          const SizedBox(height: 12),
          Align(alignment: Alignment.centerLeft, child: refreshButton),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: titleBlock),
        refreshButton,
      ],
    );
  }

  // ── 2. Summary & Category Overview ───────────────────────

  Widget _buildSummarySection(double width) {
    return _section<DashboardSummary>(
      state: _summary,
      onRetry: () {
        _loadSummary();
        _loadCategorySales();
      },
      loadingHeight: 300,
      builder: (summary) => _buildTopOverview(summary, width),
    );
  }

  Widget _buildTopOverview(DashboardSummary s, double width) {
    final isDesktop = width >= _bpDesktop;
    final isTablet = width >= _bpTablet;

    final primaryCards = _buildPrimaryCardGrid(s, width);
    final categoryCard = _buildCategorySalesCard();
    final secondaryStrip = _buildSecondaryCardStrip(s, width);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (isDesktop || isTablet)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: isDesktop ? 6 : 5, child: primaryCards),
              SizedBox(width: isDesktop ? 20 : 16),
              Expanded(flex: isDesktop ? 5 : 5, child: categoryCard),
            ],
          )
        else ...[
          primaryCards,
          const SizedBox(height: 16),
          categoryCard,
        ],
        const SizedBox(height: 16),
        secondaryStrip,
      ],
    );
  }

  Widget _buildPrimaryCardGrid(DashboardSummary s, double width) {
    final cards = <_SummaryCardData>[
      _SummaryCardData(
        label: "Today's Sales",
        value: _money(s.totalSales),
        subtitle: '${_percent(s.salesGrowth)} vs yesterday',
        subtitleColor: s.salesGrowth >= 0 ? const Color(0xFF059669) : const Color(0xFFDC2626),
        subtitleIcon: s.salesGrowth >= 0 ? Icons.trending_up_rounded : Icons.trending_down_rounded,
        icon: Icons.payments_rounded,
        iconBg: const Color(0xFFECFDF5),
        iconColor: const Color(0xFF059669),
      ),
      _SummaryCardData(
        label: 'Net Sales',
        value: _money(s.netSales),
        subtitle: 'After discounts, before tax',
        icon: Icons.account_balance_wallet_rounded,
        iconBg: const Color(0xFFECFDF5),
        iconColor: const Color(0xFF059669),
        highlighted: true,
      ),
      _SummaryCardData(
        label: 'Total Orders',
        value: _count(s.totalOrders),
        subtitle: '${_count(s.prevTotalOrders)} yesterday',
        icon: Icons.receipt_long_rounded,
        iconBg: const Color(0xFFEEF2FF),
        iconColor: const Color(0xFF4F46E5),
      ),
      _SummaryCardData(
        label: 'Avg. Order Value',
        value: _money(s.avgOrderValue),
        subtitle: 'Prev: ${_money(s.prevAvgOrderValue)}',
        icon: Icons.shopping_bag_rounded,
        iconBg: const Color(0xFFFFFBEB),
        iconColor: const Color(0xFFD97706),
      ),
    ];

    const gap = 14.0;
    const cardHeight = 140.0;

    final isDesktop = width >= _bpDesktop;
    final isTablet = width >= _bpTablet;
    final availableWidth = isDesktop
        ? (width - 20) * (6 / 11)
        : isTablet
            ? (width - 16) * 0.5
            : width;

    final isSingleCol = availableWidth < 300;
    final itemWidth = isSingleCol ? availableWidth : (availableWidth - gap) / 2;

    return Wrap(
      spacing: gap,
      runSpacing: gap,
      children: cards
          .map((data) => SizedBox(
                width: itemWidth > 0 ? itemWidth : availableWidth,
                height: cardHeight,
                child: _buildSummaryCard(data),
              ))
          .toList(),
    );
  }


  Widget _buildCategorySalesCard() {
    return _card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: const Color(0xFFECFDF5),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.donut_large_rounded,
                    color: Color(0xFF10B981),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Category Sales',
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posTextDark,
                          letterSpacing: -0.3,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        "Today's revenue contribution",
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                if (_categorySales.data != null && !_categorySales.data!.isEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      '${_categorySales.data!.categories.length} Categories',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            _section<CategorySalesData>(
              state: _categorySales,
              onRetry: _loadCategorySales,
              loadingHeight: 200,
              isEmpty: (data) => data.isEmpty,
              emptyBuilder: () => Container(
                height: 200,
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.donut_small_rounded,
                        color: AppConstants.posTextLight,
                        size: 22,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'No Category Sales Yet Today',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Category breakdown updates with completed orders.',
                      style: GoogleFonts.inter(fontSize: 11, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
              builder: (data) => CategoryDonutChart(data: data.toTopCategories(5)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSecondaryCardStrip(DashboardSummary s, double width) {
    final top = s.topProduct;

    final cards = <_SummaryCardData>[
      _SummaryCardData(
        label: "Today's Revenue",
        value: _money(s.totalRevenue),
        subtitle: '${_percent(s.revenueGrowth)} vs yesterday',
        subtitleColor: s.revenueGrowth >= 0 ? const Color(0xFF059669) : const Color(0xFFDC2626),
        subtitleIcon: s.revenueGrowth >= 0 ? Icons.trending_up_rounded : Icons.trending_down_rounded,
        icon: Icons.account_balance_rounded,
        iconBg: const Color(0xFFECFEFF),
        iconColor: const Color(0xFF0891B2),
      ),
      _SummaryCardData(
        label: 'Discounts Given',
        value: _money(s.totalDiscount),
        valueColor: const Color(0xFFDC2626),
        subtitle: '${s.discountRate.toStringAsFixed(1)}% of gross sales',
        icon: Icons.local_offer_rounded,
        iconBg: const Color(0xFFFEF2F2),
        iconColor: const Color(0xFFDC2626),
      ),
      _SummaryCardData(
        label: 'Tax Collected',
        value: _money(s.totalTax),
        subtitle: '${s.taxRate.toStringAsFixed(1)}% effective rate',
        icon: Icons.request_quote_rounded,
        iconBg: const Color(0xFFF5F3FF),
        iconColor: const Color(0xFF7C3AED),
      ),
      _SummaryCardData(
        label: 'Top Product',
        value: top?.name ?? '—',
        valueFontSize: 16,
        subtitle: top != null ? 'Trending #1 today' : 'No sales yet today',
        icon: Icons.star_rounded,
        iconBg: const Color(0xFFFFF7ED),
        iconColor: const Color(0xFFEA580C),
      ),
      _SummaryCardData(
        label: 'Top Sold Qty',
        value: top != null ? '${_count(top.quantity)} units' : '0 units',
        subtitle: top?.name ?? 'No sales yet today',
        icon: Icons.inventory_2_rounded,
        iconBg: const Color(0xFFEFF6FF),
        iconColor: const Color(0xFF2563EB),
      ),
    ].map((data) => _buildSummaryCard(data)).toList();

    final columns = width >= 1500
        ? 5
        : width >= _bpDesktop
            ? 5
            : width >= _bpTablet
                ? 3
                : width >= _bpMobile
                    ? 2
                    : 1;

    const gap = 14.0;
    final itemWidth = (width - (gap * (columns - 1))) / columns;
    const double cardHeight = 138.0;

    return Wrap(
      spacing: gap,
      runSpacing: gap,
      children: cards
          .map((card) => SizedBox(
                width: itemWidth > 0 ? itemWidth : width,
                height: cardHeight,
                child: card,
              ))
          .toList(),
    );
  }


  Widget _buildSummaryCard(_SummaryCardData data) {
    final highlighted = data.highlighted;
    final labelColor = highlighted ? AppConstants.posTextDark : AppConstants.posTextMedium;
    final valueColor = data.valueColor ?? AppConstants.posTextDark;
    final subtitleColor = data.subtitleColor ?? (highlighted ? const Color(0xFF047857) : AppConstants.posTextLight);

    return Container(
      height: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: highlighted ? const Color(0xFFECFDF5) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: highlighted ? const Color(0xFF10B981) : AppConstants.posBorderMedium,
          width: highlighted ? 1.5 : 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: highlighted
                ? const Color(0xFF10B981).withValues(alpha: 0.12)
                : Colors.black.withValues(alpha: 0.03),
            blurRadius: highlighted ? 8 : 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    data.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: labelColor,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Light tint behind a darker icon of the same hue.
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: highlighted ? const Color(0xFFD1FAE5) : data.iconBg,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  data.icon,
                  size: 18,
                  color: data.iconColor,
                ),
              ),
            ],
          ),
          Text(
            data.value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: data.valueFontSize,
              fontWeight: FontWeight.w800,
              color: valueColor,
              letterSpacing: -0.5,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          Row(
            children: [
              if (data.subtitleIcon != null) ...[
                Icon(data.subtitleIcon, size: 13, color: subtitleColor),
                const SizedBox(width: 3),
              ],
              Expanded(
                child: Text(
                  data.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: subtitleColor,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── 3. Revenue analytics ──────────────────────────────────

  Widget _buildAnalyticsCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Revenue Analytics',
                        style: GoogleFonts.inter(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _chartMode == 'daily'
                            ? 'Revenue over the last 7 days'
                            : 'Revenue over the last 7 weeks',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                _buildModeToggle(),
              ],
            ),
          ),
          const SizedBox(height: 6),
          _section<List<SalesTrendPoint>>(
            state: _trend,
            onRetry: _loadTrend,
            loadingHeight: 246,
            isEmpty: (series) => series.isEmpty || series.every((p) => p.revenue == 0),
            emptyBuilder: () => _emptyState(
              icon: Icons.show_chart_rounded,
              title: 'No revenue recorded yet',
              message: 'Completed orders will appear here as soon as sales are made.',
              height: 246,
            ),
            builder: (series) => Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 12, 16),
              child: SalesLineChart(series: series),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModeToggle() {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _modeChip('Daily', 'daily'),
          _modeChip('Weekly', 'weekly'),
        ],
      ),
    );
  }

  Widget _modeChip(String label, String mode) {
    final selected = _chartMode == mode;
    return GestureDetector(
      onTap: () => _setChartMode(mode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppConstants.posGreen : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ),
    );
  }

  // ── 4. Top selling ────────────────────────────────────────

  Widget _buildTopSellingCard() {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 12, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Top Selling',
                    style: GoogleFonts.inter(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                TextButton(
                  onPressed: _toggleTopProductLimit,
                  style: TextButton.styleFrom(
                    foregroundColor: AppConstants.posGreen,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    _topProductLimit == 5 ? 'View All' : 'Show Less',
                    style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
          _section<List<TopProduct>>(
            state: _topProducts,
            onRetry: _loadTopProducts,
            loadingHeight: 260,
            isEmpty: (products) => products.isEmpty,
            emptyBuilder: () => _emptyState(
              icon: Icons.inventory_2_outlined,
              title: 'No products sold today',
              message: 'Best sellers appear here once orders are completed.',
              height: 240,
            ),
            builder: (products) => Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 14),
              child: Column(
                children: products.map(_buildTopProductRow).toList(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopProductImage(String? imageUrl) {
    return CachedUrlImage(
      imageUrl: imageUrl,
      fit: BoxFit.cover,
      fallback: _productPlaceholder(),
    );
  }

  Widget _buildTopProductRow(TopProduct product) {
    final positive = product.growth >= 0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: SizedBox(
              width: 42,
              height: 42,
              child: _buildTopProductImage(product.imageUrl),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  product.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 2),
                Text(
                  '${_count(product.quantity)} units sold',
                  style: GoogleFonts.inter(fontSize: 11, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                _money(product.revenue),
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 2),
              Text(
                _percent(product.growth),
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: positive ? const Color(0xFF059669) : const Color(0xFFDC2626),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _productPlaceholder() {
    return Container(
      color: const Color(0xFFF1F5F9),
      child: const Icon(Icons.restaurant_rounded, size: 18, color: AppConstants.posTextLight),
    );
  }

  // ── 5. Recent orders ──────────────────────────────────────

  Widget _buildRecentOrdersCard(double width) {
    final isCompact = width < _bpTablet;

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: isCompact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _recentOrdersTitle(),
                      const SizedBox(height: 12),
                      _recentOrdersActions(),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(child: _recentOrdersTitle()),
                      _recentOrdersActions(),
                    ],
                  ),
          ),
          _section<RecentOrdersPage>(
            state: _orders,
            onRetry: () => _loadOrders(page: _ordersPage),
            loadingHeight: 300,
            isEmpty: (page) => page.orders.isEmpty,
            emptyBuilder: () => _emptyState(
              icon: Icons.receipt_long_outlined,
              title: 'No orders yet',
              message: 'Orders show up here the moment they are placed.',
              height: 260,
            ),
            builder: (page) => Column(
              children: [
                _buildOrdersTable(page, width),
                const Divider(height: 1, color: AppConstants.posBorder),
                _buildPaginationBar(page.pagination, isCompact),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _recentOrdersTitle() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Recent Orders',
          style: GoogleFonts.inter(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 2),
        Text(
          'Last $_ordersPerPage transactions per page',
          style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );
  }

  Widget _recentOrdersActions() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton.icon(
          onPressed: () => _loadOrders(page: _ordersPage),
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: Text(
            'Reload',
            style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppConstants.posTextMedium,
            side: const BorderSide(color: AppConstants.posBorderMedium),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          ),
        ),
        if (widget.onNewOrder != null) ...[
          const SizedBox(width: 10),
          ElevatedButton.icon(
            onPressed: widget.onNewOrder,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(
              'New Order',
              style: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
            ),
          ),
        ],
      ],
    );
  }

  /// Column flexes, shared by the header row and every data row.
  static const List<int> _columnFlex = [3, 3, 2, 3, 3, 4];
  static const double _tableMinWidth = 880;

  Widget _buildOrdersTable(RecentOrdersPage page, double width) {
    final table = Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          color: const Color(0xFFF8FAFC),
          child: Row(
            children: [
              _headerCell('ORDER ID', _columnFlex[0]),
              _headerCell('CUSTOMER', _columnFlex[1]),
              _headerCell('AMOUNT', _columnFlex[2]),
              _headerCell('PAYMENT', _columnFlex[3]),
              _headerCell('STATUS', _columnFlex[4]),
              _headerCell('DATE & TIME', _columnFlex[5]),
            ],
          ),
        ),
        const Divider(height: 1, color: AppConstants.posBorder),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: page.orders.length,
          separatorBuilder: (_, _) => const Divider(height: 1, color: Color(0xFFF8FAFC)),
          itemBuilder: (_, i) => _buildOrderRow(page.orders[i]),
        ),
      ],
    );

    // Below the table's natural width, scroll it horizontally rather than
    // crushing six columns into a phone viewport.
    if (width >= _tableMinWidth) return table;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(width: _tableMinWidth, child: table),
    );
  }

  Widget _headerCell(String label, int flex) {
    return Expanded(
      flex: flex,
      child: Text(
        label,
        style: GoogleFonts.inter(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          color: const Color(0xFF64748B),
          letterSpacing: 0.4,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  Widget _buildOrderRow(RecentOrder order) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
      child: Row(
        children: [
          Expanded(
            flex: _columnFlex[0],
            child: Text(
              '#${order.orderNumber}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppConstants.posGreenDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          Expanded(
            flex: _columnFlex[1],
            child: Text(
              order.customerName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          Expanded(
            flex: _columnFlex[2],
            child: Text(
              _money(order.grandTotal),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          Expanded(
            flex: _columnFlex[3],
            child: Row(
              children: [
                Icon(_paymentIcon(order.paymentMethod), size: 15, color: AppConstants.posTextMedium),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    order.paymentMethod,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            flex: _columnFlex[4],
            child: Align(
              alignment: Alignment.centerLeft,
              child: _statusBadge(order.orderStatus),
            ),
          ),
          Expanded(
            flex: _columnFlex[5],
            child: Text(
              _dateTime(order.createdAt),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  IconData _paymentIcon(String method) {
    final lower = method.trim().toLowerCase();
    if (lower.contains('split')) return Icons.call_split_rounded;
    if (lower.contains('cash')) return Icons.payments_rounded;
    if (lower.contains('card') ||
        lower.contains('credit') ||
        lower.contains('debit')) {
      return Icons.credit_card_rounded;
    }
    if (lower.contains('upi') ||
        lower.contains('qr') ||
        lower.contains('gpay') ||
        lower.contains('phonepe') ||
        lower.contains('paytm')) {
      return Icons.qr_code_rounded;
    }
    if (lower.contains('wallet')) return Icons.account_balance_wallet_rounded;
    if (lower.contains('counter')) return Icons.point_of_sale_rounded;
    return Icons.receipt_rounded;
  }

  Widget _statusBadge(String status) {
    Color bg = const Color(0xFFECFDF5);
    Color fg = const Color(0xFF059669);
    String label = 'Completed';

    if (status == 'Pending') {
      bg = const Color(0xFFEFF6FF);
      fg = const Color(0xFF2563EB);
      label = 'Pending';
    } else if (status == 'KitchenIn') {
      bg = const Color(0xFFFFF7ED);
      fg = const Color(0xFFEA580C);
      label = 'Kitchen In';
    } else if (status == 'Cancelled' || status == 'Canceled') {
      bg = const Color(0xFFFEF2F2);
      fg = const Color(0xFFDC2626);
      label = 'Canceled';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: fg, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(
            label,
            style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w700, color: fg).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  // ── 6. Pagination ─────────────────────────────────────────

  Widget _buildPaginationBar(PaginationMeta meta, bool isCompact) {
    final rangeText = 'Showing ${meta.firstRow}–${meta.lastRow} of ${_count(meta.total)} orders';

    final controls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _pageArrow(
          icon: Icons.chevron_left_rounded,
          enabled: meta.page > 1,
          onTap: () => _loadOrders(page: meta.page - 1),
        ),
        const SizedBox(width: 6),
        ..._pageChips(meta),
        const SizedBox(width: 6),
        _pageArrow(
          icon: Icons.chevron_right_rounded,
          enabled: meta.page < meta.totalPages,
          onTap: () => _loadOrders(page: meta.page + 1),
        ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: isCompact
          ? Column(
              children: [
                Text(
                  rangeText,
                  style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 10),
                controls,
              ],
            )
          : Row(
              children: [
                Expanded(
                  child: Text(
                    rangeText,
                    style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                controls,
              ],
            ),
    );
  }

  Widget _pageArrow({
    required IconData icon,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppConstants.posBorderMedium),
          color: Colors.white,
        ),
        child: Icon(
          icon,
          size: 20,
          color: enabled ? AppConstants.posTextDark : AppConstants.posTextLight,
        ),
      ),
    );
  }

  /// A sliding window of at most five page numbers, with first/last anchors.
  List<Widget> _pageChips(PaginationMeta meta) {
    const maxShown = 5;
    final chips = <Widget>[];

    int start = (meta.page - 2).clamp(1, meta.totalPages);
    int end = (start + maxShown - 1).clamp(1, meta.totalPages);
    if (end - start < maxShown - 1) {
      start = (end - maxShown + 1).clamp(1, meta.totalPages);
    }

    if (start > 1) {
      chips.add(_pageChip(1, meta.page));
      if (start > 2) chips.add(_ellipsis());
    }

    for (int i = start; i <= end; i++) {
      chips.add(_pageChip(i, meta.page));
    }

    if (end < meta.totalPages) {
      if (end < meta.totalPages - 1) chips.add(_ellipsis());
      chips.add(_pageChip(meta.totalPages, meta.page));
    }

    return chips;
  }

  Widget _pageChip(int pageNum, int currentPage) {
    final selected = pageNum == currentPage;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: InkWell(
        onTap: selected ? null : () => _loadOrders(page: pageNum),
        borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: selected ? AppConstants.posGreen : Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected ? AppConstants.posGreen : AppConstants.posBorderMedium,
            ),
          ),
          child: Center(
            child: Text(
              '$pageNum',
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? Colors.white : AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ),
      ),
    );
  }

  Widget _ellipsis() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Text('…', style: GoogleFonts.inter(fontSize: 14, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
    );
  }

  // ── Shared building blocks ────────────────────────────────

  Widget _card({required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posBorderMedium),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }

  /// Renders one section's loading / error / empty / data state.
  ///
  /// A refetch that already has data dims the previous render instead of
  /// tearing it down, and a failed refetch keeps the stale rows visible with
  /// an inline notice rather than dropping to a full-card error.
  Widget _section<T>({
    required _Async<T> state,
    required VoidCallback onRetry,
    required Widget Function(T data) builder,
    required double loadingHeight,
    bool Function(T data)? isEmpty,
    Widget Function()? emptyBuilder,
  }) {
    final data = state.data;

    if (data == null) {
      if (state.error != null) {
        return _errorState(state.error!, onRetry, loadingHeight);
      }
      return _loadingState(loadingHeight);
    }

    if (isEmpty != null && isEmpty(data) && !state.loading) {
      return emptyBuilder?.call() ?? _emptyState(height: loadingHeight);
    }

    return Column(
      children: [
        if (state.error != null) _staleNotice(state.error!, onRetry),
        Opacity(opacity: state.loading ? 0.55 : 1, child: builder(data)),
      ],
    );
  }

  Widget _loadingState(double height) {
    return SizedBox(
      height: height,
      child: const Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(color: AppConstants.posGreen, strokeWidth: 2.5),
        ),
      ),
    );
  }

  Widget _errorState(String message, VoidCallback onRetry, double height) {
    return Container(
      height: height,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.wifi_off_rounded, color: Color(0xFFDC2626), size: 22),
            ),
            const SizedBox(height: 10),
            Text(
              'Could not load this section',
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 4),
            Text(
              message,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: onRetry,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppConstants.posGreen,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
              ),
              child: Text(
                'Try Again',
                style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _staleNotice(String message, VoidCallback onRetry) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: const Color(0xFFFFFBEB),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, size: 16, color: Color(0xFFD97706)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Showing last known data — $message',
              style: GoogleFonts.inter(fontSize: 11.5, color: const Color(0xFF92400E)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFF92400E),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              'Retry',
              style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  Widget _emptyState({
    IconData icon = Icons.inbox_rounded,
    String title = 'Nothing to show yet',
    String message = 'Data will appear here once activity is recorded.',
    double height = 220,
  }) {
    return Container(
      height: height,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: AppConstants.posTextLight, size: 22),
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: GoogleFonts.inter(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 4),
          Text(
            message,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }
}

/// Presentation data for one summary card.
class _SummaryCardData {
  final String label;
  final String value;
  final String subtitle;
  final IconData icon;
  final Color iconBg;
  final Color iconColor;
  final Color? valueColor;
  final Color? subtitleColor;
  final IconData? subtitleIcon;
  final double valueFontSize;

  /// Renders as the filled accent tile (Net Sales).
  final bool highlighted;

  const _SummaryCardData({
    required this.label,
    required this.value,
    required this.subtitle,
    required this.icon,
    required this.iconBg,
    required this.iconColor,
    this.valueColor,
    this.subtitleColor,
    this.subtitleIcon,
    this.valueFontSize = 22,
    this.highlighted = false,
  });
}
