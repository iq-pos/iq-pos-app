import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../services/analytics_service.dart';
import '../services/report_generation_service.dart';
import '../services/report_print_service.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/date_range_picker_popup.dart';
import 'category_analysis_screen.dart';
import 'product_analysis_screen.dart';
import 'reports_folder_screen.dart';

enum AnalyticsView {
  overview,
  productAnalysis,
  categoryAnalysis,
}

class AnalyticsDashboardScreen extends StatefulWidget {
  final AnalyticsView initialView;

  const AnalyticsDashboardScreen({
    super.key,
    this.initialView = AnalyticsView.overview,
  });

  @override
  State<AnalyticsDashboardScreen> createState() => _AnalyticsDashboardScreenState();
}

class _AnalyticsDashboardScreenState extends State<AnalyticsDashboardScreen> {
  late AnalyticsView _currentView;
  bool _isLoading = true;

  // Date Range state
  late DateTime _startDate;
  late DateTime _endDate;

  // Raw API response data
  Map<String, dynamic>? _stats;
  List<Map<String, dynamic>> _allDailyData = [];
  Map<String, dynamic> _paymentBreakdown = {};
  Map<String, dynamic> _orderTypeBreakdown = {};
  List<dynamic> _productAnalysis = [];
  List<dynamic> _categoryAnalysis = [];

  // Printing state
  bool _isPrinting = false;

  // Chart windowing state (7-day window)
  int _windowStartIndex = 0;

  // Tooltip / hover state on chart
  int? _hoveredBarIndex;

  @override
  void initState() {
    super.initState();
    _currentView = widget.initialView;

    // Default to last 7 days ending today
    final now = DateTime.now();
    _endDate = DateTime(now.year, now.month, now.day);
    _startDate = _endDate.subtract(const Duration(days: 6));

    _loadAnalytics();
    ReportGenerationService.instance.addListener(_onReportServiceChange);
    ReportGenerationService.instance.checkAndResumeActiveJob();
  }

  @override
  void dispose() {
    ReportGenerationService.instance.removeListener(_onReportServiceChange);
    super.dispose();
  }

  void _onReportServiceChange() {
    if (mounted) setState(() {});
  }

  String _formatDateForApi(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _formatDateForDisplay(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return '${months[dt.month - 1]} ${dt.day}';
  }

  String _formatCurrency(num value) {
    return '₹${value.toStringAsFixed(2).replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (Match m) => '${m[1]},',
    )}';
  }

  String _formatNumber(num value) {
    return value.toString().replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (Match m) => '${m[1]},',
    );
  }

  Future<void> _loadAnalytics() async {
    setState(() {
      _isLoading = true;
    });

    final sStr = _formatDateForApi(_startDate);
    final eStr = _formatDateForApi(_endDate);

    final res = await AnalyticsService.instance.getAnalytics(
      startDate: sStr,
      endDate: eStr,
    );

    if (!mounted) return;

    if (res['success'] == true) {
      final stats = res['stats'] as Map<String, dynamic>? ?? {};
      final rawDaily = (res['daily_data'] as List<dynamic>? ?? [])
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();

      // If database has 0 total orders, automatically offer to seed sample data
      if (stats['total_orders'] == 0 && rawDaily.every((d) => (d['revenue'] as num) == 0)) {
        final seedRes = await AnalyticsService.instance.seedSampleData();
        if (seedRes['success'] != true && mounted) {
          ApiErrorToaster.showIfStandardFailure(context, result: seedRes);
        }
        final reFetch = await AnalyticsService.instance.getAnalytics(
          startDate: sStr,
          endDate: eStr,
        );
        if (!mounted) return;
        if (reFetch['success'] == true) {
          setState(() {
            _stats = reFetch['stats'] as Map<String, dynamic>? ?? {};
            _allDailyData = (reFetch['daily_data'] as List<dynamic>? ?? [])
                .map((item) => Map<String, dynamic>.from(item as Map))
                .toList();
            _paymentBreakdown = Map<String, dynamic>.from(
                reFetch['payment_breakdown'] as Map? ?? {});
            _orderTypeBreakdown = Map<String, dynamic>.from(
                reFetch['order_type_breakdown'] as Map? ?? {});
            _productAnalysis = reFetch['product_analysis'] as List<dynamic>? ?? [];
            _categoryAnalysis = reFetch['category_analysis'] as List<dynamic>? ?? [];
            _initWindowIndex();
            _isLoading = false;
          });
          return;
        }
        ApiErrorToaster.showIfStandardFailure(context, result: reFetch);
      }

      setState(() {
        _stats = stats;
        _allDailyData = rawDaily;
        _paymentBreakdown = Map<String, dynamic>.from(
            res['payment_breakdown'] as Map? ?? {});
        _orderTypeBreakdown = Map<String, dynamic>.from(
            res['order_type_breakdown'] as Map? ?? {});
        _productAnalysis = res['product_analysis'] as List<dynamic>? ?? [];
        _categoryAnalysis = res['category_analysis'] as List<dynamic>? ?? [];
        _initWindowIndex();
        _isLoading = false;
      });
    } else {
      setState(() {
        _isLoading = false;
      });
      ApiErrorToaster.showIfStandardFailure(context, result: res);
    }
  }

  /// Initialize the 7-day window start index.
  void _initWindowIndex() {
    if (_allDailyData.length <= 7) {
      _windowStartIndex = 0;
    } else {
      _windowStartIndex = _allDailyData.length - 7;
    }
  }

  /// Navigation: Previous 7 days window
  void _prevWindow() {
    if (_windowStartIndex > 0) {
      setState(() {
        _windowStartIndex = (_windowStartIndex - 7).clamp(0, _allDailyData.length - 1);
      });
    }
  }

  /// Navigation: Next 7 days window
  void _nextWindow() {
    if (_windowStartIndex + 7 < _allDailyData.length) {
      setState(() {
        _windowStartIndex = (_windowStartIndex + 7).clamp(0, _allDailyData.length - 1);
      });
    }
  }

  /// Date Range Picker Popup
  Future<void> _selectDateRange() async {
    final picked = await showDialog<DateTimeRange>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: CompactDateRangePickerPopup(
          initialStartDate: _startDate,
          initialEndDate: _endDate,
        ),
      ),
    );

    if (picked != null) {
      setState(() {
        _startDate = picked.start;
        _endDate = picked.end;
      });
      _loadAnalytics();
    }
  }

  void _navigateToView(AnalyticsView view) {
    setState(() {
      _currentView = view;
    });
  }

  // ── Report Generation & Download ───────────────────────────────

  // ── Report Generation ───────────────────────────────────────────

  Future<void> _generateReport() async {
    final ok = await ReportGenerationService.instance.startReportGeneration(
      startDate: _startDate,
      endDate: _endDate,
    );
    if (!ok && mounted && ReportGenerationService.instance.errorMessage != null) {
      final errMsg = ReportGenerationService.instance.errorMessage!;
      if (!ApiErrorToaster.showIfStandardFailure(context, message: errMsg)) {
        _showSnack(errMsg);
      }
    }
  }


  void _openReportsFolder() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => const ReportsFolderScreen(),
      ),
    );
  }


  // ── Thermal Print ────────────────────────────────────────────────

  Future<void> _printReport() async {
    if (_stats == null) {
      _showSnack('No data to print. Please load analytics first.');
      return;
    }

    setState(() => _isPrinting = true);

    try {
      final result = await ReportPrintService.printReport(
        stats: _stats!,
        paymentBreakdown: _paymentBreakdown,
        orderTypeBreakdown: _orderTypeBreakdown,
        productAnalysis: _productAnalysis,
        categoryAnalysis: _categoryAnalysis,
        startDate: _formatDateForApi(_startDate),
        endDate: _formatDateForApi(_endDate),
      );

      if (!mounted) return;

      if (result.success) {
        final successMsg = result.error != null
            ? '✅ Report printed to ${result.printerName ?? 'printers'} (Partial failure: ${result.error})'
            : '✅ Report printed to ${result.printerName ?? 'printers'}';
        _showSnack(successMsg, isSuccess: true);
      } else {
        _showSnack('Print failed: ${result.error ?? 'Unknown error'}');
      }
    } catch (e) {
      if (mounted) _showSnack('Print error: $e');
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  void _showSnack(String msg, {bool isSuccess = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isSuccess ? const Color(0xFF10B981) : const Color(0xFFEF4444),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(16),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    switch (_currentView) {
      case AnalyticsView.productAnalysis:
        return ProductAnalysisScreen(
          initialStartDate: _startDate,
          initialEndDate: _endDate,
          onBack: () => _navigateToView(AnalyticsView.overview),
          onNavigateToCategory: () => _navigateToView(AnalyticsView.categoryAnalysis),
        );
      case AnalyticsView.categoryAnalysis:
        return CategoryAnalysisScreen(
          initialStartDate: _startDate,
          initialEndDate: _endDate,
          onBack: () => _navigateToView(AnalyticsView.overview),
          onNavigateToProduct: () => _navigateToView(AnalyticsView.productAnalysis),
        );
      case AnalyticsView.overview:
        return Container(
          color: const Color(0xFFF8FAFC),
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(28.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildTopHeader(),
                  const SizedBox(height: 20),
                  _buildTabBar(),
                  const SizedBox(height: 24),
                  _buildSummaryCards(),
                  const SizedBox(height: 28),
                  _buildOverviewLayout(),
                  const SizedBox(height: 28),
                  _buildBreakdownRow(),
                ],
              ),
            ),
          ),
        );
    }
  }

  // ── 1. Top Header ────────────────────────────────────────────────
  Widget _buildTopHeader() {
    final rangeText = '${_formatDateForDisplay(_startDate)} - ${_formatDateForDisplay(_endDate)}';

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Analytics Overview',
                style: GoogleFonts.inter(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: const Color(0xFF0F172A),
                  letterSpacing: -0.5,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              // const SizedBox(height: 4),
              // Text(
              //   "Monitor your restaurant's performance and growth metrics.",
              //   maxLines: 1,
              //   overflow: TextOverflow.ellipsis,
              //   style: GoogleFonts.inter(
              //     fontSize: 14,
              //     color: const Color(0xFF64748B),
              //     fontWeight: FontWeight.w400,
              //   ),
              // ),
            ],
          ),
        ),
        const SizedBox(width: 16),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Date Range Display Container
            InkWell(
              onTap: _selectDateRange,
              borderRadius: BorderRadius.circular(10),
              child: Container(
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.02),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.calendar_today_outlined,
                      size: 16,
                      color: Color(0xFF64748B),
                    ),
                    const SizedBox(width: 10),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'RANGE',
                          style: GoogleFonts.inter(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF94A3B8),
                            letterSpacing: 0.5,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          rangeText,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF1E293B),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            // Apply Filter Button
            SizedBox(
              height: 46,
              child: ElevatedButton(
                onPressed: _loadAnalytics,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF10B981),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                child: Text(
                  'Apply Filter',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(width: 8),
        // ── Browse PDF Button (Always Available) ──
        SizedBox(
          height: 46,
          child: OutlinedButton.icon(
            onPressed: _openReportsFolder,
            icon: const Icon(Icons.folder_open_rounded, size: 18, color: Color(0xFF059669)),
            label: Text(
              'Browse PDF',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF0F172A),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: Color(0xFFCBD5E1)),
              backgroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        // ── Generate Report Button (always visible) ──
        SizedBox(
          height: 46,
          child: ElevatedButton.icon(
            onPressed: ReportGenerationService.instance.isBusy
                ? null
                : _generateReport,
            icon: ReportGenerationService.instance.isBusy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(
                    Icons.picture_as_pdf_outlined,
                    size: 18,
                  ),
            label: Text(
              ReportGenerationService.instance.displayProgressText,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF6366F1),
              foregroundColor: Colors.white,
              disabledBackgroundColor: const Color(0xFF6366F1).withValues(alpha: 0.7),
              disabledForegroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        // ── Print Report Button ──
        SizedBox(
          height: 46,
          child: ElevatedButton.icon(
            onPressed: (_isPrinting || _isLoading) ? null : _printReport,
            icon: _isPrinting
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.print_outlined, size: 18),
            label: Text(
              _isPrinting ? 'Printing...' : 'Print Report',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF0EA5E9),
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── Tab Bar Selector ─────────────────────────────────────────────
  Widget _buildTabBar() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF2F6),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildTabButton(
            label: 'Overview',
            icon: Icons.dashboard_outlined,
            isSelected: _currentView == AnalyticsView.overview,
            onTap: () => _navigateToView(AnalyticsView.overview),
          ),
          const SizedBox(width: 4),
          _buildTabButton(
            label: 'Product Analysis',
            icon: Icons.inventory_2_outlined,
            isSelected: _currentView == AnalyticsView.productAnalysis,
            onTap: () => _navigateToView(AnalyticsView.productAnalysis),
          ),
          const SizedBox(width: 4),
          _buildTabButton(
            label: 'Category Analysis',
            icon: Icons.grid_view_rounded,
            isSelected: _currentView == AnalyticsView.categoryAnalysis,
            onTap: () => _navigateToView(AnalyticsView.categoryAnalysis),
          ),
        ],
      ),
    );
  }

  Widget _buildTabButton({
    required String label,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.06),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : [],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? const Color(0xFF10B981) : const Color(0xFF64748B),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                color: isSelected ? const Color(0xFF0F172A) : const Color(0xFF64748B),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      ),
    );
  }

  // ── Overview Summary Cards Row ───────────────────────────────────
  Widget _buildSummaryCards() {
    final totalOrders = _stats?['total_orders'] ?? 0;
    final completed = _stats?['completed_orders'] ?? 0;
    final pending = _stats?['pending_orders'] ?? 0;
    final cancelled = _stats?['cancelled_orders'] ?? 0;

    final completionRate = _stats?['completion_rate'] ?? 0;
    final cancellationRate = _stats?['cancellation_rate'] ?? 0;
    final ordersGrowth = _stats?['orders_growth'] ?? 0.0;

    return Row(
      children: [
        // Card 1: TOTAL ORDERS
        Expanded(
          child: _buildSummaryCard(
            title: 'TOTAL ORDERS',
            value: _formatNumber(totalOrders),
            badgeText: '${ordersGrowth >= 0 ? '+' : ''}${ordersGrowth.toStringAsFixed(1)}%',
            badgeBg: const Color(0xFFD1FAE5),
            badgeTextColor: const Color(0xFF059669),
            icon: Icons.receipt_long_outlined,
            iconBg: const Color(0xFFECFDF5),
            iconColor: const Color(0xFF10B981),
          ),
        ),
        const SizedBox(width: 16),
        // Card 2: COMPLETED
        Expanded(
          child: _buildSummaryCard(
            title: 'COMPLETED',
            value: _formatNumber(completed),
            badgeText: '$completionRate% Rate',
            badgeBg: const Color(0xFFDBEAFE),
            badgeTextColor: const Color(0xFF2563EB),
            icon: Icons.check_circle_outline,
            iconBg: const Color(0xFFEFF6FF),
            iconColor: const Color(0xFF3B82F6),
          ),
        ),
        const SizedBox(width: 16),
        // Card 3: PENDING
        Expanded(
          child: _buildSummaryCard(
            title: 'PENDING',
            value: _formatNumber(pending),
            badgeText: 'Avg 12m',
            badgeBg: const Color(0xFFFEF3C7),
            badgeTextColor: const Color(0xFFD97706),
            icon: Icons.hourglass_empty_rounded,
            iconBg: const Color(0xFFFFFBEB),
            iconColor: const Color(0xFFF59E0B),
          ),
        ),
        const SizedBox(width: 16),
        // Card 4: CANCELLED
        Expanded(
          child: _buildSummaryCard(
            title: 'CANCELLED',
            value: _formatNumber(cancelled),
            badgeText: '$cancellationRate%',
            badgeBg: const Color(0xFFFEE2E2),
            badgeTextColor: const Color(0xFFDC2626),
            icon: Icons.cancel_outlined,
            iconBg: const Color(0xFFFEF2F2),
            iconColor: const Color(0xFFEF4444),
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryCard({
    required String title,
    required String value,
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
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (badgeText.contains('+'))
                      const Padding(
                        padding: EdgeInsets.only(right: 2),
                        child: Icon(Icons.trending_up, size: 13, color: Color(0xFF059669)),
                      ),
                    Text(
                      badgeText,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: badgeTextColor,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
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
                  height: 32,
                  width: 80,
                  margin: const EdgeInsets.only(top: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(6),
                  ),
                )
              : Text(
                  value,
                  style: GoogleFonts.inter(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF0F172A),
                    letterSpacing: -0.5,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
        ],
      ),
    );
  }

  // ── Overview Layout: 3 Cards Side-by-Side ─────────────────────────
  Widget _buildOverviewLayout() {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 1050) {
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 2,
                  child: _buildRevenueAnalysisCard(),
                ),
                const SizedBox(width: 20),
                Expanded(
                  flex: 1,
                  child: _buildSalesSummaryCard(),
                ),
                const SizedBox(width: 20),
                Expanded(
                  flex: 1,
                  child: _buildProductCategoryCard(),
                ),
              ],
            ),
          );
        } else if (constraints.maxWidth >= 700) {
          return Column(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 6,
                    child: _buildRevenueAnalysisCard(),
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    flex: 4,
                    child: _buildSalesSummaryCard(),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              _buildProductCategoryCard(),
            ],
          );
        } else {
          return Column(
            children: [
              _buildRevenueAnalysisCard(),
              const SizedBox(height: 20),
              _buildSalesSummaryCard(),
              const SizedBox(height: 20),
              _buildProductCategoryCard(),
            ],
          );
        }
      },
    );
  }

  // ── Revenue Analysis Card (Chart) ─────────────────────────────────
  Widget _buildRevenueAnalysisCard() {
    final totalRevenue = (_stats?['net_sales'] as num?)?.toDouble() ?? (_stats?['total_revenue'] as num?)?.toDouble() ?? 0.0;
    final revenueGrowth = (_stats?['revenue_growth'] as num?)?.toDouble() ?? 0.0;

    final visibleWindow = _getVisible7DayWindow();
    final canPrev = _windowStartIndex > 0;
    final canNext = _windowStartIndex + 7 < _allDailyData.length;

    final windowEndIndex = (_windowStartIndex + 7).clamp(0, _allDailyData.length);
    final rangeWindowInfo = _allDailyData.isEmpty
        ? ''
        : 'Day ${_windowStartIndex + 1} - $windowEndIndex of ${_allDailyData.length}';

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
                      Icons.payments_outlined,
                      color: Color(0xFF10B981),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Revenue Analysis',
                    style: GoogleFonts.inter(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF0F172A),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Weekly',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF0F172A),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'NET SALES REVENUE',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF94A3B8),
                      letterSpacing: 0.5,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text(
                        _formatCurrency(totalRevenue),
                        style: GoogleFonts.inter(
                          fontSize: 32,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF0F172A),
                          letterSpacing: -0.5,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFD1FAE5),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.trending_up, size: 14, color: Color(0xFF059669)),
                            const SizedBox(width: 2),
                            Text(
                              '${revenueGrowth >= 0 ? '' : ''}${revenueGrowth.toStringAsFixed(1)}%',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF059669),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              Row(
                children: [
                  if (_allDailyData.length > 7) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        rangeWindowInfo,
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF64748B),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  IconButton(
                    onPressed: canPrev ? _prevWindow : null,
                    tooltip: 'Previous 7 days',
                    icon: Icon(
                      Icons.arrow_back_ios_rounded,
                      size: 16,
                      color: canPrev ? const Color(0xFF0F172A) : const Color(0xFFCBD5E1),
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: canPrev ? const Color(0xFFF1F5F9) : const Color(0xFFF8FAFC),
                      padding: const EdgeInsets.all(8),
                      minimumSize: const Size(36, 36),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    onPressed: canNext ? _nextWindow : null,
                    tooltip: 'Next 7 days',
                    icon: Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 16,
                      color: canNext ? const Color(0xFF0F172A) : const Color(0xFFCBD5E1),
                    ),
                    style: IconButton.styleFrom(
                      backgroundColor: canPrev ? const Color(0xFFF1F5F9) : const Color(0xFFF8FAFC),
                      padding: const EdgeInsets.all(8),
                      minimumSize: const Size(36, 36),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 28),
          _build7DayBarChart(visibleWindow),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> _getVisible7DayWindow() {
    if (_allDailyData.isEmpty) {
      const days = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];
      return List.generate(
        7,
        (i) => {
          'date': '2026-07-${24 + i}',
          'day': days[i],
          'formatted_date': 'Jul ${24 + i}',
          'revenue': 0.0,
          'total_orders': 0,
        },
      );
    }

    final end = (_windowStartIndex + 7).clamp(0, _allDailyData.length);
    final slice = _allDailyData.sublist(_windowStartIndex, end);

    while (slice.length < 7) {
      slice.add({
        'date': '',
        'day': '—',
        'formatted_date': '—',
        'revenue': 0.0,
        'total_orders': 0,
      });
    }

    return slice;
  }

  Widget _build7DayBarChart(List<Map<String, dynamic>> windowData) {
    if (_isLoading) {
      return SizedBox(
        height: 260,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const CircularProgressIndicator(color: Color(0xFF10B981), strokeWidth: 2.5),
              const SizedBox(height: 12),
              Text(
                'Loading chart data...',
                style: GoogleFonts.inter(color: const Color(0xFF64748B), fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      );
    }

    double maxRevenue = 0.0;
    for (final d in windowData) {
      final rev = (d['revenue'] as num?)?.toDouble() ?? 0.0;
      if (rev > maxRevenue) maxRevenue = rev;
    }
    if (maxRevenue == 0) maxRevenue = 1000.0;

    return SizedBox(
      height: 280,
      child: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: List.generate(4, (index) {
                    return const Divider(
                      color: Color(0xFFF1F5F9),
                      thickness: 1.2,
                      height: 1,
                    );
                  }),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: List.generate(7, (i) {
                    final dayObj = windowData[i];
                    final rev = (dayObj['revenue'] as num?)?.toDouble() ?? 0.0;
                    final totalOrders = dayObj['total_orders'] ?? 0;
                    final dateLabel = dayObj['formatted_date'] ?? '';

                    final heightFactor = (rev / maxRevenue).clamp(0.05, 1.0);
                    final isHovered = _hoveredBarIndex == i;

                    return Expanded(
                      child: MouseRegion(
                        onEnter: (_) => setState(() => _hoveredBarIndex = i),
                        onExit: (_) => setState(() => _hoveredBarIndex = null),
                        child: GestureDetector(
                          onTap: () {
                            setState(() {
                              _hoveredBarIndex = (_hoveredBarIndex == i) ? null : i;
                            });
                          },
                          child: Stack(
                            alignment: Alignment.bottomCenter,
                            clipBehavior: Clip.none,
                            children: [
                              if (isHovered && rev > 0)
                                Positioned(
                                  bottom: (200 * heightFactor) + 10,
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 150),
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF0F172A),
                                      borderRadius: BorderRadius.circular(8),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withOpacity(0.15),
                                          blurRadius: 8,
                                          offset: const Offset(0, 4),
                                        ),
                                      ],
                                    ),
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          dateLabel,
                                          style: GoogleFonts.inter(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w500,
                                            color: const Color(0xFF94A3B8),
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                        Text(
                                          _formatCurrency(rev),
                                          style: GoogleFonts.inter(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                        Text(
                                          '$totalOrders orders',
                                          style: GoogleFonts.inter(
                                            fontSize: 10,
                                            color: const Color(0xFF34D399),
                                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              Align(
                                alignment: Alignment.bottomCenter,
                                child: Container(
                                  width: 48,
                                  height: 200 * heightFactor,
                                  decoration: BoxDecoration(
                                    color: isHovered
                                        ? const Color(0xFF059669)
                                        : (rev > 0 ? const Color(0xFF10B981) : const Color(0xFFE2E8F0)),
                                    borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(8),
                                    ),
                                    boxShadow: isHovered
                                        ? [
                                            BoxShadow(
                                              color: const Color(0xFF10B981).withOpacity(0.3),
                                              blurRadius: 10,
                                              offset: const Offset(0, 4),
                                            ),
                                          ]
                                        : [],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: List.generate(7, (i) {
              final dayObj = windowData[i];
              final dayAbbr = dayObj['day'] ?? '';
              final isHovered = _hoveredBarIndex == i;

              return Expanded(
                child: Text(
                  dayAbbr,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: isHovered ? FontWeight.w800 : FontWeight.w700,
                    color: isHovered ? const Color(0xFF10B981) : const Color(0xFF94A3B8),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  // ── Product & Category Card ──────────────────────────────────────
  Widget _buildProductCategoryCard() {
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
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.donut_large_rounded,
                      color: Color(0xFF3B82F6),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Product & Category Analysis',
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF0F172A),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          'Menu performance & insights',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: const Color(0xFF64748B),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1, color: Color(0xFFF1F5F9)),
              const SizedBox(height: 18),
              Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: const Color(0xFFECFDF5),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.inventory_2_outlined,
                      color: Color(0xFF10B981),
                      size: 16,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Product Sales Ranking',
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF334155),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.grid_view_rounded,
                      color: Color(0xFF3B82F6),
                      size: 16,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Category Revenue Share',
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF334155),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 20),
          // View Analysis button
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _navigateToView(AnalyticsView.productAnalysis),
              icon: const Icon(Icons.auto_graph_rounded, size: 16, color: Colors.white),
              label: Text(
                'View Analysis',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF3B82F6),
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Sales Summary Card ───────────────────────────────────────────
  Widget _buildSalesSummaryCard() {
    final totalSales    = AppConstants.parseDouble(_stats?['total_sales']);
    final totalDiscount = AppConstants.parseDouble(_stats?['total_discount']);
    final totalTax      = AppConstants.parseDouble(_stats?['total_tax']);
    final netSales      = AppConstants.parseDouble(_stats?['net_sales']);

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
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0FDF4),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.bar_chart_rounded,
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
                          'Sales Summary',
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF0F172A),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          '${_formatDateForDisplay(_startDate)} - ${_formatDateForDisplay(_endDate)}',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: const Color(0xFF64748B),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1, color: Color(0xFFF1F5F9)),
              const SizedBox(height: 18),
              // Total Sales row
              _buildSalesRow(
                icon: Icons.attach_money_rounded,
                iconBg: const Color(0xFFECFDF5),
                iconColor: const Color(0xFF10B981),
                label: 'Total Sales',
                value: _formatCurrency(totalSales),
                valueColor: const Color(0xFF0F172A),
              ),
              const SizedBox(height: 14),
              // Total Discount row
              _buildSalesRow(
                icon: Icons.local_offer_outlined,
                iconBg: const Color(0xFFFFF7ED),
                iconColor: const Color(0xFFF59E0B),
                label: 'Total Discount',
                value: '- ${_formatCurrency(totalDiscount)}',
                valueColor: const Color(0xFFD97706),
              ),
              const SizedBox(height: 14),
              // Total Tax row (displayed below Discount)
              _buildSalesRow(
                icon: Icons.receipt_outlined,
                iconBg: const Color(0xFFEFF6FF),
                iconColor: const Color(0xFF3B82F6),
                label: 'Total Tax',
                value: '+ ${_formatCurrency(totalTax)}',
                valueColor: const Color(0xFF2563EB),
              ),
            ],
          ),
          Column(
            children: [
              const SizedBox(height: 16),
              const Divider(height: 1, color: Color(0xFFF1F5F9)),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFA7F3D0)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.trending_up_rounded,
                            color: Color(0xFF059669), size: 18),
                        const SizedBox(width: 8),
                        Text(
                          'Net Sales',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF059669),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                    _isLoading
                        ? Container(
                            height: 16,
                            width: 60,
                            decoration: BoxDecoration(
                              color: const Color(0xFFD1FAE5),
                              borderRadius: BorderRadius.circular(4),
                            ),
                          )
                        : Text(
                            _formatCurrency(netSales),
                            style: GoogleFonts.inter(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFF059669),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSalesRow({
    required IconData icon,
    required Color iconBg,
    required Color iconColor,
    required String label,
    required String value,
    required Color valueColor,
  }) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: iconColor, size: 15),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: const Color(0xFF64748B),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _isLoading
            ? Container(
                height: 12,
                width: 50,
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(4),
                ),
              )
            : Text(
                value,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: valueColor,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
      ],
    );
  }
  // ── Breakdown Row: Payment Method + Order Type ────────────────────
  Widget _buildBreakdownRow() {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 700) {
          return IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _buildPaymentBreakdownCard()),
                const SizedBox(width: 20),
                Expanded(child: _buildOrderTypeBreakdownCard()),
              ],
            ),
          );
        }
        return Column(
          children: [
            _buildPaymentBreakdownCard(),
            const SizedBox(height: 20),
            _buildOrderTypeBreakdownCard(),
          ],
        );
      },
    );
  }

  Widget _buildPaymentBreakdownCard() {
    return Container(
      padding: const EdgeInsets.all(24),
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
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFFF0FDF4),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.payment_outlined,
                    color: Color(0xFF10B981), size: 20),
              ),
              const SizedBox(width: 12),
              Text(
                'Payment Method Breakdown',
                style: GoogleFonts.inter(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF0F172A),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (_isLoading)
            ..._buildShimmerRows(3)
          else if (_paymentBreakdown.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'No payment data for selected range',
                  style: GoogleFonts.inter(
                      fontSize: 13, color: const Color(0xFF94A3B8)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            )
          else
            ..._paymentBreakdown.entries.map((entry) {
              final data = entry.value is Map
                  ? entry.value as Map<String, dynamic>
                  : <String, dynamic>{};
              final amount =
                  (data['total_amount'] as num?)?.toDouble() ?? 0.0;
              final count =
                  (data['transaction_count'] as num?)?.toInt() ?? 0;

              // Color mapping for common and custom payment methods
              final lowerKey = entry.key.trim().toLowerCase();
              Color color = const Color(0xFF64748B);
              if (lowerKey.contains('cash')) {
                color = const Color(0xFF10B981);
              } else if (lowerKey.contains('card')) {
                color = const Color(0xFF3B82F6);
              } else if (lowerKey.contains('upi') ||
                  lowerKey.contains('qr') ||
                  lowerKey.contains('gpay') ||
                  lowerKey.contains('phonepe')) {
                color = const Color(0xFF8B5CF6);
              } else if (lowerKey.contains('wallet')) {
                color = const Color(0xFFF59E0B);
              }

              return Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        entry.key,
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF334155),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: color.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '$count txns',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: color,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      _formatCurrency(amount),
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF0F172A),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildOrderTypeBreakdownCard() {
    return Container(
      padding: const EdgeInsets.all(24),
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
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFFEFF6FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.restaurant_menu_outlined,
                    color: Color(0xFF3B82F6), size: 20),
              ),
              const SizedBox(width: 12),
              Text(
                'Order Type Breakdown',
                style: GoogleFonts.inter(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF0F172A),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
          const SizedBox(height: 20),
          if (_isLoading)
            ..._buildShimmerRows(2)
          else if (_orderTypeBreakdown.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'No order type data for selected range',
                  style: GoogleFonts.inter(
                      fontSize: 13, color: const Color(0xFF94A3B8)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            )
          else
            ..._orderTypeBreakdown.entries.map((entry) {
              final data = entry.value is Map
                  ? entry.value as Map<String, dynamic>
                  : <String, dynamic>{};
              final revenue =
                  (data['revenue'] as num?)?.toDouble() ?? 0.0;
              final count =
                  (data['order_count'] as num?)?.toInt() ?? 0;

              final label = entry.key == 'DineIn'
                  ? 'Dine-In'
                  : entry.key == 'QuickSale'
                      ? 'Quick Sale'
                      : entry.key;

              final colorMap = {
                'DineIn': const Color(0xFF6366F1),
                'QuickSale': const Color(0xFFF59E0B),
              };
              final color =
                  colorMap[entry.key] ?? const Color(0xFF64748B);

              return Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: color,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        label,
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF334155),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: color.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '$count orders',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: color,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      _formatCurrency(revenue),
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF0F172A),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  List<Widget> _buildShimmerRows(int count) {
    return List.generate(
      count,
      (i) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Container(
          height: 20,
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(6),
          ),
        ),
      ),
    );
  }
}
