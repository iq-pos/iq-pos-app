import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../services/analytics_service.dart';
import '../widgets/analysis_tab_header.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/circular_percent_indicator.dart';
import '../widgets/product_image.dart';
import '../widgets/product_sales_line_chart.dart';
import '../widgets/product_units_bar_chart.dart';
import 'category_analysis_screen.dart';

class ProductAnalysisScreen extends StatefulWidget {
  final DateTime? initialStartDate;
  final DateTime? initialEndDate;
  final VoidCallback? onBack;
  final VoidCallback? onNavigateToCategory;

  const ProductAnalysisScreen({
    super.key,
    this.initialStartDate,
    this.initialEndDate,
    this.onBack,
    this.onNavigateToCategory,
  });

  @override
  State<ProductAnalysisScreen> createState() => _ProductAnalysisScreenState();
}

class _ProductAnalysisScreenState extends State<ProductAnalysisScreen> {
  bool _isLoading = true;

  late DateTime _startDate;
  late DateTime _endDate;

  Map<String, dynamic>? _summary;
  List<Map<String, dynamic>> _top5HighValue = [];
  List<Map<String, dynamic>> _top5MostSold = [];
  List<Map<String, dynamic>> _dailyTrend = [];
  List<Map<String, dynamic>> _low5Products = [];

  // Elegant accent color palette for circular progress rings
  static const List<Color> _ringColors = [
    Color(0xFF10B981), // #1 Emerald
    Color(0xFF3B82F6), // #2 Blue
    Color(0xFF8B5CF6), // #3 Purple
    Color(0xFFF59E0B), // #4 Amber
    Color(0xFF06B6D4), // #5 Cyan
  ];

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _endDate = widget.initialEndDate ?? DateTime(now.year, now.month, now.day);
    _startDate = widget.initialStartDate ?? _endDate.subtract(const Duration(days: 6));

    _loadProductAnalysis();
  }

  String _formatDateForApi(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _formatCurrency(num value) {
    return '₹${value.toStringAsFixed(2).replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (Match m) => '${m[1]},',
    )}';
  }

  Future<void> _loadProductAnalysis() async {
    setState(() {
      _isLoading = true;
    });

    final sStr = _formatDateForApi(_startDate);
    final eStr = _formatDateForApi(_endDate);

    final res = await AnalyticsService.instance.getProductAnalysis(
      fromDate: sStr,
      toDate: eStr,
    );

    if (!mounted) return;

    if (res['success'] == true) {
      setState(() {
        _summary = res['summary'] as Map<String, dynamic>? ?? {};

        // Top 5 High-Value products
        final rawHighValue = (res['top_5_high_value'] as List<dynamic>? ?? res['top_5'] as List<dynamic>? ?? []);
        _top5HighValue = rawHighValue
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();

        // Top 5 Most Sold Products (Ranked by quantity)
        final rawMostSold = (res['top_5_most_sold'] as List<dynamic>? ??
            res['top_5_by_units'] as List<dynamic>? ??
            res['top_5'] as List<dynamic>? ??
            []);
        _top5MostSold = rawMostSold
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();

        // Daily trend data for line chart
        _dailyTrend = (res['daily_trend'] as List<dynamic>? ?? [])
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();

        // Low 5 Products
        _low5Products = (res['low_5'] as List<dynamic>? ?? [])
            .map((item) => Map<String, dynamic>.from(item as Map))
            .toList();

        _isLoading = false;
      });
    } else {
      setState(() {
        _isLoading = false;
      });
      ApiErrorToaster.showIfStandardFailure(context, result: res);
    }
  }

  void _onTabChanged(AnalysisScreenTab tab) {
    if (tab == AnalysisScreenTab.product) return;

    if (widget.onNavigateToCategory != null) {
      widget.onNavigateToCategory!();
    } else {
      Navigator.of(context).pushReplacement(
        PageRouteBuilder(
          pageBuilder: (context, animation, secondaryAnimation) => CategoryAnalysisScreen(
            initialStartDate: _startDate,
            initialEndDate: _endDate,
          ),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
          transitionDuration: const Duration(milliseconds: 150),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFF8FAFC),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnalysisTabHeader(
                currentTab: AnalysisScreenTab.product,
                title: 'Product Analysis',
                subtitle: 'Comprehensive performance breakdown, high-value rankings, and volume trends.',
                startDate: _startDate,
                endDate: _endDate,
                onDateRangeChanged: (range) {
                  setState(() {
                    _startDate = range.start;
                    _endDate = range.end;
                  });
                  _loadProductAnalysis();
                },
                onApplyFilter: _loadProductAnalysis,
                onTabChanged: _onTabChanged,
                onBack: widget.onBack,
              ),
              const SizedBox(height: 24),
              _buildSummaryCards(),
              const SizedBox(height: 28),
              _buildTop5VisualSection(),
              const SizedBox(height: 28),
              _buildLow5Card(),
            ],
          ),
        ),
      ),
    );
  }

  // ── 1. Top Summary Cards Row ──────────────────────────────────────
  Widget _buildSummaryCards() {
    final mostUnits = _summary?['most_units_sold'] as Map<String, dynamic>?;
    final attention = _summary?['attention_needed'] as Map<String, dynamic>?;
    final topSales  = _summary?['top_sales_value'] as Map<String, dynamic>?;
    final bestPerf  = _summary?['best_performer'] as Map<String, dynamic>?;

    return Row(
      children: [
        // Card 1: Most Units Sold
        Expanded(
          child: _buildMetricCard(
            title: 'MOST UNITS SOLD',
            mainValue: mostUnits?['product_name']?.toString() ?? '—',
            subValue: '${mostUnits?['total_units_sold'] ?? 0} Units Sold',
            badgeText: 'Top Volume',
            badgeBg: const Color(0xFFD1FAE5),
            badgeTextColor: const Color(0xFF059669),
            icon: Icons.local_fire_department_rounded,
            iconBg: const Color(0xFFECFDF5),
            iconColor: const Color(0xFF10B981),
          ),
        ),
        const SizedBox(width: 16),
        // Card 2: Attention Needed
        Expanded(
          child: _buildMetricCard(
            title: 'ATTENTION NEEDED',
            mainValue: attention?['product_name']?.toString() ?? '—',
            subValue: '${attention?['total_units_sold'] ?? 0} Units Sold',
            badgeText: 'Low Sales',
            badgeBg: const Color(0xFFFEE2E2),
            badgeTextColor: const Color(0xFFDC2626),
            icon: Icons.warning_amber_rounded,
            iconBg: const Color(0xFFFEF2F2),
            iconColor: const Color(0xFFEF4444),
          ),
        ),
        const SizedBox(width: 16),
        // Card 3: Top Sales Value
        Expanded(
          child: _buildMetricCard(
            title: 'TOP SALES VALUE',
            mainValue: topSales?['product_name']?.toString() ?? '—',
            subValue: _formatCurrency(AppConstants.parseDouble(topSales?['total_sales'])),
            badgeText: 'Highest Value',
            badgeBg: const Color(0xFFDBEAFE),
            badgeTextColor: const Color(0xFF2563EB),
            icon: Icons.payments_outlined,
            iconBg: const Color(0xFFEFF6FF),
            iconColor: const Color(0xFF3B82F6),
          ),
        ),
        const SizedBox(width: 16),
        // Card 4: Best Performing Product
        Expanded(
          child: _buildMetricCard(
            title: 'BEST PERFORMER',
            mainValue: bestPerf?['product_name']?.toString() ?? '—',
            subValue: '${bestPerf?['total_units_sold'] ?? 0} Units • ${_formatCurrency(AppConstants.parseDouble(bestPerf?['total_sales']))}',
            badgeText: 'Overall Best',
            badgeBg: const Color(0xFFFEF3C7),
            badgeTextColor: const Color(0xFFD97706),
            icon: Icons.emoji_events_rounded,
            iconBg: const Color(0xFFFFFBEB),
            iconColor: const Color(0xFFF59E0B),
          ),
        ),
      ],
    );
  }

  Widget _buildMetricCard({
    required String title,
    required String mainValue,
    required String subValue,
    required String badgeText,
    required Color badgeBg,
    required Color badgeTextColor,
    required IconData icon,
    required Color iconBg,
    required Color iconColor,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFF1F5F9)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  badgeText,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: badgeTextColor,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            title,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF94A3B8),
              letterSpacing: 0.5,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 4),
          _isLoading
              ? Container(
                  height: 24,
                  width: 140,
                  margin: const EdgeInsets.only(top: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(6),
                  ),
                )
              : Text(
                  mainValue,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF0F172A),
                    letterSpacing: -0.3,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
          const SizedBox(height: 4),
          _isLoading
              ? Container(
                  height: 14,
                  width: 90,
                  margin: const EdgeInsets.only(top: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(4),
                  ),
                )
              : Text(
                  subValue,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: const Color(0xFF64748B),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
        ],
      ),
    );
  }

  // ── 2. Visual Analysis Section (Left: Top 5 High-Value + Line Chart, Right: Top 5 Most Sold Green Bar Chart) ──
  Widget _buildTop5VisualSection() {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 1050) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 1, child: _buildHighValueVisualCard()),
              const SizedBox(width: 24),
              Expanded(flex: 1, child: _buildMostSoldBarCard()),
            ],
          );
        } else {
          return Column(
            children: [
              _buildHighValueVisualCard(),
              const SizedBox(height: 24),
              _buildMostSoldBarCard(),
            ],
          );
        }
      },
    );
  }

  // ── Left Card: Top 5 High-Value Products + Line Chart ─────────────
  Widget _buildHighValueVisualCard() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFF1F5F9)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Card Header
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.auto_graph_rounded,
                  color: Color(0xFF10B981),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Top 5 High-Value Products',
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF0F172A),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      'Revenue contribution & percentage share',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: const Color(0xFF64748B),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 14),

          // 5 Products with Animated Circular Percentage Progress Rings
          if (_isLoading)
            _buildLoadingState('Loading high-value products...')
          else if (_top5HighValue.isEmpty)
            _buildEmptyState('No high-value sales recorded in this period', Icons.inventory_2_outlined)
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _top5HighValue.length,
              separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF8FAFC)),
              itemBuilder: (context, index) {
                final item = _top5HighValue[index];
                return _buildHighValueProductRow(item, index);
              },
            ),

          const SizedBox(height: 20),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 16),

          // Sales Value Trend Subheader
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Sales Value Trend',
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF0F172A),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              Text(
                'Timeline value progression',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: const Color(0xFF94A3B8),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Modern Line Chart
          if (_isLoading)
            _buildLoadingState('Loading sales trend chart...')
          else
            ProductSalesLineChart(dailyTrend: _dailyTrend, height: 180),
        ],
      ),
    );
  }

  Widget _buildHighValueProductRow(Map<String, dynamic> item, int index) {
    final name = item['product_name']?.toString() ?? 'Product';
    final category = item['category']?.toString() ?? item['category_name']?.toString() ?? 'General';
    final sales = AppConstants.parseDouble(item['total_sales_value'] ?? item['sales_amount']);
    final pct = (item['percentage'] ?? item['percentage_contribution'] as num?)?.toDouble() ?? 0.0;
    final color = _ringColors[index % _ringColors.length];

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          // Animated Circular Indicator with Percentage in Center
          CircularPercentIndicator(
            percentage: pct,
            radius: 25,
            strokeWidth: 4.5,
            progressColor: color,
            backgroundColor: const Color(0xFFF1F5F9),
          ),
          const SizedBox(width: 14),

          // Product Name & Category
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF0F172A),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 3),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Text(
                    category,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF64748B),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),

          // Sales Amount Value
          Text(
            _formatCurrency(sales),
            style: GoogleFonts.inter(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: const Color(0xFF0F172A),
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  // ── Right Card: Top 5 Most Sold Products Modern Green Bar Chart ───
  Widget _buildMostSoldBarCard() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFF1F5F9)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.bar_chart_rounded,
                  color: Color(0xFF10B981),
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Top 5 Most Sold Products',
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF0F172A),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    Text(
                      'Highest units sold & item volume',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: const Color(0xFF64748B),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 20),

          // Progressive Animated Green Bar Chart
          if (_isLoading)
            _buildLoadingState('Loading units sold chart...')
          else
            ProductUnitsBarChart(
              products: _top5MostSold,
              height: 380,
            ),
        ],
      ),
    );
  }

  // ── 3. Low Sales 5 Products Section ──────────────────────────────
  Widget _buildLow5Card() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFF1F5F9)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.02),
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
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.trending_down_rounded,
                  color: Color(0xFFEF4444),
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Low Sales Products',
                    style: GoogleFonts.inter(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF0F172A),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  Text(
                    'Lowest performing products requiring attention',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: const Color(0xFF64748B),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 12),
          if (_isLoading)
            _buildLoadingState('Loading low sales data...')
          else if (_low5Products.isEmpty)
            _buildEmptyState('No low-performing products recorded', Icons.check_circle_outline)
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _low5Products.length,
              separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF8FAFC)),
              itemBuilder: (context, index) {
                final item = _low5Products[index];
                return _buildLowProductRow(item, index + 1);
              },
            ),
        ],
      ),
    );
  }

  Widget _buildLowProductRow(Map<String, dynamic> item, int rank) {
    final name = item['product_name']?.toString() ?? 'Product';
    final category = item['category']?.toString() ?? item['category_name']?.toString() ?? 'General';
    final imageUrl = item['product_image']?.toString() ?? item['image_url']?.toString();
    final units = AppConstants.parseInt(item['total_units_sold'] ?? item['units_sold'], 0);
    final sales = AppConstants.parseDouble(item['total_sales_value'] ?? item['sales_amount']);
    final price = AppConstants.parseDouble(item['selling_price'] ?? item['price']);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: const Color(0xFFFEE2E2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(
              child: Text(
                '#$rank',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFFDC2626),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _buildProductThumbnail(imageUrl, name),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF0F172A),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 2),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    category,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF64748B),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$units sold',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFFDC2626),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 2),
              Text(
                _formatCurrency(sales),
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF0F172A),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              Text(
                '₹${price.toStringAsFixed(2)} / ea',
                style: GoogleFonts.inter(
                  fontSize: 10,
                  fontWeight: FontWeight.w500,
                  color: const Color(0xFF94A3B8),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildProductThumbnail(String? imageUrl, String name) {
    return Container(
      width: 42,
      height: 42,
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: CachedUrlImage(
          imageUrl: imageUrl,
          fit: BoxFit.cover,
          fallback: _buildInitialFallback(name),
        ),
      ),
    );
  }

  Widget _buildInitialFallback(String name) {
    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'P';
    return Center(
      child: Text(
        initial,
        style: GoogleFonts.inter(
          fontSize: 15,
          fontWeight: FontWeight.w800,
          color: const Color(0xFF64748B),
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  Widget _buildEmptyState(String message, IconData icon) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 24),
      child: Center(
        child: Column(
          children: [
            Icon(icon, size: 32, color: const Color(0xFFCBD5E1)),
            const SizedBox(height: 8),
            Text(
              message,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF94A3B8),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLoadingState(String message) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36),
      child: Center(
        child: Column(
          children: [
            const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: Color(0xFF10B981),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              message,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF94A3B8),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      ),
    );
  }
}
