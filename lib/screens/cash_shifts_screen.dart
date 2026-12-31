import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../models/cash_shift_model.dart';
import '../models/tax_model.dart';
import '../models/terminal_model.dart';
import '../services/app_mode_controller.dart';
import '../services/cash_float_service.dart';
import '../services/receipt_service.dart';
import '../services/socket_service.dart';
import '../services/terminal_service.dart';
import '../utils/api_error_helper.dart';
import '../utils/currency.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/app_dropdown.dart';
import '../widgets/cash_float/drawer_status_pill.dart';
import '../widgets/date_range_picker_popup.dart';

/// Preset options for the Shift History Quick Range dropdown selector.
enum ShiftQuickRange {
  today('Today', 0),
  yesterday('Yesterday', 1),
  last7Days('Last 7 Days', 7),
  last30Days('Last 30 Days', 30),
  allTime('All Time', -1);

  final String label;
  final int daysBack;

  const ShiftQuickRange(this.label, this.daysBack);
}

/// Screen for viewing historical Cash Register Shifts, detailed shift reconciliations,
/// reprint of Z-Reports, and Admin Consolidated Daily Reports.
class CashShiftsScreen extends StatefulWidget {
  final VoidCallback? onMenuToggle;
  final bool showDrawerPill;
  final int initialTabIndex;

  const CashShiftsScreen({
    super.key,
    this.onMenuToggle,
    this.showDrawerPill = true,
    this.initialTabIndex = 1,
  });

  @override
  State<CashShiftsScreen> createState() => _CashShiftsScreenState();
}

class _CashShiftsScreenState extends State<CashShiftsScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  int _lastTabIndex = 1;

  // ── Tab 0: Active Shift State ──
  bool _isLoadingActiveShift = false;
  CashShiftModel? _activeShift;

  // ── Tab 1: Shift History State ──
  bool _isLoadingHistory = false;
  List<CashShiftModel> _shifts = [];
  int _totalShiftsCount = 0;
  DateTime _startDate = DateTime.now();
  DateTime _endDate = DateTime.now();
  ShiftQuickRange? _selectedQuickRange = ShiftQuickRange.today;
  int? _selectedTerminalId;
  String _selectedStatus = 'All';
  List<TerminalModel> _terminals = [];

  // ── Tab 2: Daily Consolidated Report State ──
  bool _isLoadingDaily = false;
  DateTime _dailyStartDate = DateTime.now();
  DateTime _dailyEndDate = DateTime.now();
  Map<String, dynamic>? _dailySummary;
  List<dynamic> _dailyShifts = [];

  // ── Tab 3: Terminal Shift Report State ──
  bool _isLoadingTerminalReport = false;
  String? _terminalReportError;
  DateTime _terminalStartDate = DateTime.now();
  DateTime _terminalEndDate = DateTime.now();
  int? _selectedReportTerminalId;
  List<Map<String, dynamic>> _terminalReports = [];
  Map<String, dynamic>? _selectedTerminalDetail;
  List<dynamic> _selectedTerminalShifts = [];
  List<dynamic> _selectedTerminalTransactions = [];
  List<dynamic> _selectedTerminalOrders = [];
  List<dynamic> _selectedTerminalRefunds = [];
  StreamSubscription? _cashFloatSub;

  // ── Print Loading State ──
  final Set<String> _printingZReportKeys = <String>{};
  bool _isPrintingDaily = false;

  String _zReportPrintKey(int shiftId, {int? terminalId}) =>
      'z_${shiftId}_${terminalId ?? 0}';

  @override
  void initState() {
    super.initState();
    _lastTabIndex = widget.initialTabIndex;
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: widget.initialTabIndex,
    );
    _tabController.addListener(_handleTabSelection);

    _loadTerminals();
    if (widget.initialTabIndex == 0) {
      _fetchActiveShift();
    } else {
      _fetchShiftsHistory();
    }

    // Real-time listener: refresh current tab when shifts are opened, closed, or updated
    _cashFloatSub = SocketService.instance.onCashFloatEvent.listen((event) {
      if (AppModeController.instance.isOfflineMode) return;
      final ev = event['event']?.toString();
      if (ev == 'closed' || ev == 'opened' || ev == 'transaction') {
        if (mounted) {
          if (_tabController.index == 0) {
            _fetchActiveShift();
          } else if (_tabController.index == 1) {
            _fetchShiftsHistory();
          } else if (_tabController.index == 2) {
            _fetchDailyConsolidated();
          } else if (_tabController.index == 3) {
            _fetchTerminalShiftReport();
          }
        }
      }
    });
  }

  void _handleTabSelection() {
    if (_tabController.index != _lastTabIndex) {
      _lastTabIndex = _tabController.index;
      if (_lastTabIndex == 0) {
        _fetchActiveShift();
      } else if (_lastTabIndex == 1) {
        // Return to default today's shifts view
        _startDate = DateTime.now();
        _endDate = DateTime.now();
        _selectedQuickRange = ShiftQuickRange.today;
        _selectedStatus = 'All';
        _fetchShiftsHistory();
      } else if (_lastTabIndex == 2) {
        if (_dailySummary == null) _fetchDailyConsolidated();
      } else if (_lastTabIndex == 3) {
        if (_terminalReports.isEmpty) _fetchTerminalShiftReport();
      }
    }
  }

  @override
  void dispose() {
    _cashFloatSub?.cancel();
    _tabController.removeListener(_handleTabSelection);
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadTerminals() async {
    final res = await TerminalService.instance.fetchTerminals(includeInactive: true);
    if (res['success'] == true && mounted) {
      final list = (res['terminals'] as List?)?.whereType<TerminalModel>().toList() ?? [];
      setState(() {
        _terminals = list;
        if (_selectedTerminalId != null &&
            !_terminals.any((t) => t.id == _selectedTerminalId)) {
          _selectedTerminalId = null;
        }
      });
    }
  }

  double? _parseNullableDouble(dynamic val) {
    if (val == null) return null;
    if (val is num) return val.toDouble();
    return double.tryParse(val.toString());
  }

  String _formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _formatDateTime(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${_formatDate(dt)} $hh:$mm';
  }

  String get _dailyStartDateStr => _formatDate(_dailyStartDate);
  String get _dailyEndDateStr => _formatDate(_dailyEndDate);
  bool get _isDailySingleDay => _dailyStartDateStr == _dailyEndDateStr;
  String get _dailyDateRangeLabel => _isDailySingleDay
      ? _dailyStartDateStr
      : '$_dailyStartDateStr  →  $_dailyEndDateStr';
  bool get _isDailyTodayOnly {
    final todayStr = _formatDate(DateTime.now());
    return _dailyStartDateStr == todayStr && _dailyEndDateStr == todayStr;
  }

  String get _terminalStartDateStr => _formatDate(_terminalStartDate);
  String get _terminalEndDateStr => _formatDate(_terminalEndDate);
  bool get _isTerminalSingleDay => _terminalStartDateStr == _terminalEndDateStr;
  String get _terminalDateRangeLabel => _isTerminalSingleDay
      ? _terminalStartDateStr
      : '$_terminalStartDateStr  →  $_terminalEndDateStr';
  bool get _isTerminalTodayOnly {
    final todayStr = _formatDate(DateTime.now());
    return _terminalStartDateStr == todayStr && _terminalEndDateStr == todayStr;
  }

  // ══════════════════════════════════════════════════════
  //  DATA FETCHING
  // ══════════════════════════════════════════════════════

  /// Retrieves and displays only the latest currently open shift across terminals.
  /// Does not filter by today's date, allowing active shifts from previous days to show.
  Future<void> _fetchActiveShift() async {
    if (!mounted || _isLoadingActiveShift) return;
    setState(() => _isLoadingActiveShift = true);

    try {
      final res = await CashFloatService.instance.fetchCurrentShiftWithStatus();
      if (!mounted) return;
      if (!res.requestSucceeded) {
        ApiErrorToaster.show(context, isOffline: res.isOffline);
      }
      setState(() {
        _isLoadingActiveShift = false;
        _activeShift = (res.shift != null && res.shift!.isOpen) ? res.shift : null;
      });
    } catch (_) {
      if (mounted) {
        setState(() => _isLoadingActiveShift = false);
      }
    }
  }

  /// Retrieves shift history for the selected date range and filters.
  /// By default, filters by Today's date without injecting older active shifts.
  Future<void> _fetchShiftsHistory() async {
    if (!mounted || _isLoadingHistory) return;
    setState(() => _isLoadingHistory = true);

    final startStr = _formatDate(_startDate);
    final endStr = _formatDate(_endDate);

    final res = await CashFloatService.instance.fetchShifts(
      startDate: startStr,
      endDate: endStr,
      terminalId: _selectedTerminalId,
      status: _selectedStatus == 'All' ? null : _selectedStatus,
      includeActive: true,
      page: 1,
      limit: 100,
    );

    if (!mounted) return;

    List<CashShiftModel> fetchedShifts = <CashShiftModel>[];
    int totalCount = 0;

    if (res['success'] == true) {
      final rawShifts = res['shifts'];
      if (rawShifts is List) {
        fetchedShifts = rawShifts.whereType<CashShiftModel>().toList();
      }
      totalCount = AppConstants.parseInt(res['total'], fetchedShifts.length);
    } else {
      ApiErrorToaster.showIfStandardFailure(context, result: res);
    }

    // Sort: open shifts for this date range first, then descending by id
    fetchedShifts.sort((a, b) {
      if (a.isOpen && !b.isOpen) return -1;
      if (!a.isOpen && b.isOpen) return 1;
      return b.id.compareTo(a.id);
    });

    setState(() {
      _isLoadingHistory = false;
      _shifts = fetchedShifts;
      _totalShiftsCount = totalCount;
    });
  }

  Future<void> _fetchDailyConsolidated() async {
    if (!mounted) return;
    setState(() => _isLoadingDaily = true);

    final res = await CashFloatService.instance.fetchDailyConsolidated(
      startDate: _dailyStartDateStr,
      endDate: _dailyEndDateStr,
    );

    if (!mounted) return;
    if (res['success'] != true) {
      ApiErrorToaster.showIfStandardFailure(context, result: res);
    }
    setState(() {
      _isLoadingDaily = false;
      if (res['success'] == true) {
        final rawSummary = res['summary'];
        final rawShifts = res['shifts'];
        _dailySummary = rawSummary is Map ? Map<String, dynamic>.from(rawSummary) : null;
        _dailyShifts = rawShifts is List ? List<dynamic>.from(rawShifts) : [];
      } else {
        _dailySummary = null;
        _dailyShifts = [];
      }
    });
  }

  Future<void> _fetchTerminalShiftReport() async {
    if (!mounted) return;
    setState(() {
      _isLoadingTerminalReport = true;
      _terminalReportError = null;
    });

    final res = await CashFloatService.instance.fetchTerminalShiftReport(
      startDate: _terminalStartDateStr,
      endDate: _terminalEndDateStr,
      terminalId: _selectedReportTerminalId,
    );

    if (!mounted) return;
    if (res['success'] != true) {
      ApiErrorToaster.showIfStandardFailure(context, result: res);
    }
    setState(() {
      _isLoadingTerminalReport = false;
      if (res['success'] == true) {
        final rawTerminals = res['terminals'];
        _terminalReports = rawTerminals is List
            ? rawTerminals
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : [];

        if (_selectedReportTerminalId != null &&
            !_terminalReports.any((t) =>
                AppConstants.parseInt(t['terminal_id']) ==
                _selectedReportTerminalId)) {
          _selectedReportTerminalId = null;
        }

        final rawSel = res['selected_terminal'];
        _selectedTerminalDetail =
            rawSel is Map ? Map<String, dynamic>.from(rawSel) : null;
        final rawShifts = res['shifts'];
        final rawTx = res['transactions'];
        final rawOrd = res['orders'];
        final rawRef = res['refunds'];
        _selectedTerminalShifts =
            rawShifts is List ? List<dynamic>.from(rawShifts) : [];
        _selectedTerminalTransactions =
            rawTx is List ? List<dynamic>.from(rawTx) : [];
        _selectedTerminalOrders =
            rawOrd is List ? List<dynamic>.from(rawOrd) : [];
        _selectedTerminalRefunds =
            rawRef is List ? List<dynamic>.from(rawRef) : [];
      } else {
        _terminalReportError = ApiErrorHelper.sanitizeFailureMessage(
          res['message']?.toString(),
        );
        _terminalReports = [];
        _selectedTerminalDetail = null;
        _selectedTerminalShifts = [];
        _selectedTerminalTransactions = [];
        _selectedTerminalOrders = [];
        _selectedTerminalRefunds = [];
      }
    });
  }

  void _selectReportTerminal(int? terminalId) {
    setState(() {
      _selectedReportTerminalId = terminalId;
    });
    _fetchTerminalShiftReport();
  }

  void _applyQuickRange(ShiftQuickRange range) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final DateTime s;
    final DateTime e;

    switch (range) {
      case ShiftQuickRange.today:
        s = today;
        e = today;
      case ShiftQuickRange.yesterday:
        s = today.subtract(const Duration(days: 1));
        e = s;
      case ShiftQuickRange.last7Days:
        s = today.subtract(const Duration(days: 6));
        e = today;
      case ShiftQuickRange.last30Days:
        s = today.subtract(const Duration(days: 29));
        e = today;
      case ShiftQuickRange.allTime:
        s = DateTime(2025, 1, 1);
        e = today;
    }

    setState(() {
      _selectedQuickRange = range;
      _startDate = s;
      _endDate = e;
    });
    _fetchShiftsHistory();
  }

  Future<DateTimeRange?> _showCompactDateRangeDialog({
    required DateTime initialStart,
    required DateTime initialEnd,
  }) {
    return showDialog<DateTimeRange>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: CompactDateRangePickerPopup(
          initialStartDate: initialStart,
          initialEndDate: initialEnd,
        ),
      ),
    );
  }

  Future<void> _pickCustomDateRange() async {
    final range = await _showCompactDateRangeDialog(
      initialStart: _startDate,
      initialEnd: _endDate,
    );

    if (range != null && mounted) {
      setState(() {
        _selectedQuickRange = null;
        _startDate = range.start;
        _endDate = range.end;
      });
      _fetchShiftsHistory();
    }
  }

  Future<void> _pickDailyConsolidatedDateRange() async {
    final range = await _showCompactDateRangeDialog(
      initialStart: _dailyStartDate,
      initialEnd: _dailyEndDate,
    );

    if (range != null && mounted) {
      setState(() {
        _dailyStartDate = range.start;
        _dailyEndDate = range.end;
      });
      _fetchDailyConsolidated();
    }
  }

  Future<void> _pickTerminalReportDateRange() async {
    final range = await _showCompactDateRangeDialog(
      initialStart: _terminalStartDate,
      initialEnd: _terminalEndDate,
    );

    if (range != null && mounted) {
      setState(() {
        _terminalStartDate = range.start;
        _terminalEndDate = range.end;
      });
      _fetchTerminalShiftReport();
    }
  }

  // ══════════════════════════════════════════════════════
  //  PRINTING ACTIONS
  // ══════════════════════════════════════════════════════

  Future<void> _handlePrintZReport(
    CashShiftModel shift, {
    int? terminalId,
    String? terminalName,
  }) async {
    if (shift.id <= 0) return;
    final printKey = _zReportPrintKey(shift.id, terminalId: terminalId);
    if (_printingZReportKeys.contains(printKey)) return;

    setState(() => _printingZReportKeys.add(printKey));
    try {
      final summary = await CashFloatService.instance.fetchShiftSummary(
        shift.id,
        terminalId: terminalId,
      );
      if (summary == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not load shift summary for printing.'),
              backgroundColor: AppConstants.posRed,
            ),
          );
        }
        return;
      }

      final success = await ReceiptService.printShiftZReport(
        summary: summary,
        includeDetailedRevenue: true,
      );
      final label = terminalName != null && terminalName.isNotEmpty
          ? 'Shift #${shift.shiftNumber} ($terminalName)'
          : 'Shift #${shift.shiftNumber}';
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(success
                ? 'Z-Report sent to printer for $label'
                : 'Could not print Z-Report. Please verify printer connectivity.'),
            backgroundColor: success ? AppConstants.posGreen : AppConstants.posRed,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _printingZReportKeys.remove(printKey));
      }
    }
  }

  Future<void> _handlePrintDailyConsolidated() async {
    if (_dailySummary == null || _isPrintingDaily) return;
    setState(() => _isPrintingDaily = true);
    try {
      final targetLabel = _isDailySingleDay
          ? _dailyStartDateStr
          : '$_dailyStartDateStr to $_dailyEndDateStr';
      final success = await ReceiptService.printDailyConsolidatedReport(
        targetDate: targetLabel,
        summary: _dailySummary!,
        shifts: _dailyShifts,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(success
                ? 'Daily Consolidated Report sent to printer.'
                : 'Could not print Daily Report. Please check printer.'),
            backgroundColor: success ? AppConstants.posGreen : AppConstants.posRed,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isPrintingDaily = false);
      }
    }
  }

  Widget _buildGreenReportPrintButton({
    required String label,
    required bool enabled,
    required bool isPrinting,
    required VoidCallback onPressed,
    double height = 40,
    double horizontalPadding = 16,
    double fontSize = 13,
    double borderRadius = 9,
    double iconSize = 16,
  }) {
    return SizedBox(
      height: height,
      child: ElevatedButton.icon(
        onPressed: (enabled && !isPrinting) ? onPressed : null,
        icon: isPrinting
            ? SizedBox(
                width: iconSize,
                height: iconSize,
                child: const CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : Icon(Icons.print_rounded, size: iconSize),
        label: Text(
          isPrinting ? 'Printing...' : label,
          style: GoogleFonts.inter(fontSize: fontSize, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: AppConstants.posGreen,
          foregroundColor: Colors.white,
          disabledBackgroundColor: isPrinting
              ? AppConstants.posGreen.withValues(alpha: 0.85)
              : const Color(0xFFE5E7EB),
          disabledForegroundColor:
              isPrinting ? Colors.white : const Color(0xFF9CA3AF),
          elevation: 0,
          padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(borderRadius),
          ),
        ),
      ),
    );
  }

  Widget _buildPrintIconButton({
    required String tooltip,
    required bool isPrinting,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      icon: isPrinting
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppConstants.posGreen,
              ),
            )
          : const Icon(Icons.print_rounded, size: 18, color: AppConstants.posGreen),
      tooltip: isPrinting ? 'Printing...' : tooltip,
      constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
      padding: EdgeInsets.zero,
      onPressed: isPrinting ? null : onPressed,
    );
  }

  // ══════════════════════════════════════════════════════
  //  SHIFT DETAILS BREAKDOWN MODAL
  // ══════════════════════════════════════════════════════

  void _showShiftBreakdownModal(
    CashShiftModel shift, {
    int? terminalId,
    String? terminalName,
    String? terminalType,
  }) {
    showDialog(
      context: context,
      builder: (ctx) => _ShiftBreakdownDialog(
        shiftId: shift.id,
        initialShift: shift,
        terminalId: terminalId,
        terminalName: terminalName,
        terminalType: terminalType,
      ),
    );
  }

  // ══════════════════════════════════════════════════════
  //  BUILD SCREEN
  // ══════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.canPop(context);

    return Scaffold(
      backgroundColor: AppConstants.posBackground,
      body: Column(
        children: [
          _buildHeader(canPop),
          _buildTabBar(),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildActiveShiftTab(),
                _buildShiftHistoryTab(),
                _buildDailyConsolidatedTab(),
                _buildTerminalShiftReportTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader(bool canPop) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
      ),
      child: Row(
        children: [
          if (canPop) ...[
            InkWell(
              onTap: () => Navigator.pop(context),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFB),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE5E7EB)),
                ),
                child: const Icon(
                  Icons.arrow_back_rounded,
                  color: AppConstants.posTextDark,
                  size: 20,
                ),
              ),
            ),
            const SizedBox(width: 12),
          ],
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppConstants.posGreenBorder),
            ),
            child: const Icon(
              Icons.point_of_sale_rounded,
              color: AppConstants.posGreenDark,
              size: 23,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Cash Register Shifts & Reports',
                  style: GoogleFonts.inter(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                    letterSpacing: -0.2,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 2),
                Text(
                  'Shift reconciliation, physical drawer counting, and consolidated daily reports',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: AppConstants.posTextLight,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          if (widget.showDrawerPill) ...[
            const SizedBox(width: 14),
            const DrawerStatusPill(),
          ],
        ],
      ),
    );
  }

  Widget _buildTabBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
      ),
      alignment: Alignment.centerLeft,
      child: TabBar(
        controller: _tabController,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        padding: EdgeInsets.zero,
        labelPadding: const EdgeInsets.symmetric(horizontal: 18),
        dividerColor: Colors.transparent,
        labelColor: AppConstants.posGreenDark,
        unselectedLabelColor: AppConstants.posTextMedium,
        indicatorColor: AppConstants.posGreen,
        indicatorWeight: 3,
        indicatorSize: TabBarIndicatorSize.tab,
        labelStyle: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 13.5).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        unselectedLabelStyle: GoogleFonts.inter(fontWeight: FontWeight.w500, fontSize: 13.5).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        tabs: const [
          Tab(
            height: 48,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.radio_button_checked_rounded, size: 18),
                SizedBox(width: 8),
                Text('Active Shift'),
              ],
            ),
          ),
          Tab(
            height: 48,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.history_rounded, size: 18),
                SizedBox(width: 8),
                Text('Shift History'),
              ],
            ),
          ),
          Tab(
            height: 48,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.analytics_rounded, size: 18),
                SizedBox(width: 8),
                Text('Daily Consolidated Report'),
              ],
            ),
          ),
          Tab(
            height: 48,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.devices_rounded, size: 18),
                SizedBox(width: 8),
                Text('Terminal Shift Report'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════
  //  TAB 0: ACTIVE SHIFT
  // ══════════════════════════════════════════════════════

  Widget _buildActiveShiftTab() {
    return Column(
      children: [
        _buildActiveShiftHeaderBar(),
        Expanded(
          child: _isLoadingActiveShift
              ? const Center(child: CircularProgressIndicator(color: AppConstants.posGreen))
              : _activeShift == null
                  ? _buildEmptyState('No active cash register shift is currently open.')
                  : ListView(
                      padding: const EdgeInsets.all(24),
                      children: [
                        _buildShiftCard(_activeShift!),
                      ],
                    ),
        ),
      ],
    );
  }

  Widget _buildActiveShiftHeaderBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 16),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF3C7),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFFDE68A)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Color(0xFFD97706),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _activeShift != null
                      ? 'Live Active Shift: Shift #${_activeShift!.shiftNumber}'
                      : 'No Active Shift Open',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFFB45309),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          const Spacer(),
          SizedBox(
            height: 42,
            child: OutlinedButton.icon(
              onPressed: _fetchActiveShift,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(
                'Refresh',
                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppConstants.posGreenDark,
                backgroundColor: AppConstants.posGreenLight,
                side: const BorderSide(color: AppConstants.posGreenBorder),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════════════════
  //  TAB 1: SHIFT HISTORY
  // ══════════════════════════════════════════════════════

  Widget _buildShiftHistoryTab() {
    return Column(
      children: [
        _buildHistoryFilterBar(),
        _buildHistorySummaryStrip(),
        Expanded(
          child: _isLoadingHistory
              ? const Center(child: CircularProgressIndicator(color: AppConstants.posGreen))
              : _shifts.isEmpty
                  ? _buildEmptyState('No cash shifts found for the selected filters.')
                  : ListView.separated(
                      padding: const EdgeInsets.all(24),
                      itemCount: _shifts.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 16),
                      itemBuilder: (context, index) {
                        return _buildShiftCard(_shifts[index]);
                      },
                    ),
        ),
      ],
    );
  }

  Widget _filterFieldLabel(String text) {
    return Text(
      text,
      style: GoogleFonts.inter(
        fontSize: 10,
        fontWeight: FontWeight.w700,
        color: AppConstants.posTextMedium,
        letterSpacing: 0.45,
      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
    );
  }

  Widget _buildHistoryFilterBar() {
    final validSelectedTerminalId = (_selectedTerminalId == null ||
            _terminals.any((t) => t.id == _selectedTerminalId))
        ? _selectedTerminalId
        : null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(24, 14, 24, 16),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
      ),
      // Filter Controls Row: Quick Range Popup, Date Range, Terminal Popup, Status Popup, Refresh
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _filterFieldLabel('QUICK RANGE'),
              const SizedBox(height: 5),
              AppDropdown<ShiftQuickRange?>(
                key: const ValueKey('shift_history_quick_range_dropdown'),
                value: _selectedQuickRange,
                width: 185,
                hint: 'Custom Range',
                icon: Icons.today_rounded,
                maxVisibleItems: ShiftQuickRange.values.length,
                items: ShiftQuickRange.values
                    .map(
                      (preset) => AppDropdownItem<ShiftQuickRange?>(
                        value: preset,
                        label: preset.label,
                      ),
                    )
                    .toList(),
                onChanged: (val) {
                  if (val != null) {
                    _applyQuickRange(val);
                  }
                },
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _filterFieldLabel('DATE RANGE'),
              const SizedBox(height: 5),
              _buildHistoryDateRangeField(),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _filterFieldLabel('TERMINAL'),
              const SizedBox(height: 5),
              AppDropdown<int?>(
                value: validSelectedTerminalId,
                width: 230,
                hint: 'All Terminals',
                icon: Icons.point_of_sale_rounded,
                searchable: _terminals.length > 5,
                searchHint: 'Search terminal…',
                items: [
                  const AppDropdownItem<int?>(
                    value: null,
                    label: 'All Terminals',
                  ),
                  ..._terminals.map(
                    (t) => AppDropdownItem<int?>(
                      value: t.id,
                      label: t.terminalName,
                      trailing: t.terminalType,
                    ),
                  ),
                ],
                onChanged: (val) {
                  setState(() => _selectedTerminalId = val);
                  _fetchShiftsHistory();
                },
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              _filterFieldLabel('STATUS'),
              const SizedBox(height: 5),
              AppDropdown<String>(
                value: _selectedStatus,
                width: 175,
                hint: 'All Statuses',
                icon: Icons.tune_rounded,
                items: const [
                  AppDropdownItem<String>(value: 'All', label: 'All Statuses'),
                  AppDropdownItem<String>(value: 'Open', label: 'Open Shifts'),
                  AppDropdownItem<String>(value: 'Closed', label: 'Closed Shifts'),
                ],
                onChanged: (val) {
                  setState(() => _selectedStatus = val);
                  _fetchShiftsHistory();
                },
              ),
            ],
          ),
          SizedBox(
            height: 46,
            child: OutlinedButton.icon(
              onPressed: _fetchShiftsHistory,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(
                'Refresh',
                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppConstants.posGreenDark,
                backgroundColor: AppConstants.posGreenLight,
                side: const BorderSide(color: AppConstants.posGreenBorder),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompactDateRangeTrigger({
    Key? key,
    required String label,
    required bool highlighted,
    required VoidCallback onTap,
  }) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        key: key,
        onTap: onTap,
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: highlighted ? AppConstants.posGreenLight : AppConstants.posSurface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: highlighted ? AppConstants.posGreen : AppConstants.posGreenBorder,
              width: highlighted ? 1.5 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.date_range_rounded, size: 17, color: AppConstants.posGreenDark),
              const SizedBox(width: 9),
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextDark,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(width: 9),
              const Icon(Icons.keyboard_arrow_down_rounded, size: 21, color: AppConstants.posGreenDark),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHistoryDateRangeField() {
    final isCustom = _selectedQuickRange == null;
    final label = isCustom
        ? '${_formatDate(_startDate)}  →  ${_formatDate(_endDate)}'
        : 'Custom Range';

    return _buildCompactDateRangeTrigger(
      key: const ValueKey('shift_history_date_range_field'),
      label: label,
      highlighted: isCustom,
      onTap: _pickCustomDateRange,
    );
  }

  Widget _buildDailyDateRangeField() {
    return _buildCompactDateRangeTrigger(
      key: const ValueKey('daily_consolidated_date_range_field'),
      label: '$_dailyStartDateStr  →  $_dailyEndDateStr',
      highlighted: !_isDailyTodayOnly,
      onTap: _pickDailyConsolidatedDateRange,
    );
  }

  Widget _buildTerminalDateRangeField() {
    return _buildCompactDateRangeTrigger(
      key: const ValueKey('terminal_report_date_range_field'),
      label: '$_terminalStartDateStr  →  $_terminalEndDateStr',
      highlighted: !_isTerminalTodayOnly,
      onTap: _pickTerminalReportDateRange,
    );
  }

  Widget _buildHistorySummaryStrip() {
    double totalFloat = 0;
    double totalSales = 0;
    double totalRefunds = 0;
    double totalIn = 0;
    double totalOut = 0;
    double totalExpected = 0;
    double totalActual = 0;
    double totalDiscrepancy = 0;
    double totalRoundOff = 0;
    double totalNetSales = 0;
    double totalCollection = 0;

    for (final s in _shifts) {
      totalFloat += s.openingFloat;
      totalSales += s.totalCashSales;
      totalRefunds += s.totalCashRefunds;
      totalIn += s.totalCashIn;
      totalOut += s.totalCashOut;
      totalExpected += s.expectedCash;
      if (s.isClosed && s.actualCash != null) {
        totalActual += s.actualCash!;
        totalDiscrepancy += (s.discrepancy ?? 0.0);
      }
      totalRoundOff += s.roundOff;
      totalNetSales += s.zReportNetSales;
      totalCollection += s.zReportTotalCollection;
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      decoration: const BoxDecoration(
        color: Color(0xFFF9FAFB),
        border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: IntrinsicHeight(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        color: _totalShiftsCount > 0
                            ? AppConstants.posGreenLight
                            : Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _totalShiftsCount > 0
                              ? AppConstants.posGreenBorder
                              : const Color(0xFFE5E7EB),
                        ),
                      ),
                      child: Text(
                        '$_totalShiftsCount Shift${_totalShiftsCount == 1 ? '' : 's'} Found',
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                          color: _totalShiftsCount > 0
                              ? AppConstants.posGreenDark
                              : AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                    const SizedBox(width: 24),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        _stripStat('Opening Float', formatCurrency(totalFloat)),
                        _vDivider(),
                        _stripStat('Cash In', formatCurrency(totalIn)),
                        _vDivider(),
                        _stripStat('Cash Out', formatCurrency(totalOut)),
                        _vDivider(),
                        _stripStat('Cash Sales', formatCurrency(totalSales)),
                        _vDivider(),
                        _stripStat('Refunds', formatCurrency(totalRefunds)),
                        _vDivider(),
                        _stripStat('Net Expected', formatCurrency(totalExpected), bold: true),
                        _vDivider(),
                        _stripStat('Total Counted', formatCurrency(totalActual), bold: true),
                        _vDivider(),
                        _stripStat(
                          'Discrepancy',
                          totalDiscrepancy.abs() < 0.01
                              ? 'Balanced'
                              : (totalDiscrepancy > 0
                                  ? '+${formatCurrency(totalDiscrepancy)}'
                                  : '-${formatCurrency(totalDiscrepancy.abs())}'),
                          color: totalDiscrepancy.abs() < 0.01
                              ? AppConstants.posGreenDark
                              : (totalDiscrepancy > 0 ? const Color(0xFF2563EB) : const Color(0xFFDC2626)),
                          bold: true,
                        ),
                        _vDivider(),
                        _stripStat(
                          'Round Off',
                          totalRoundOff == 0
                              ? formatCurrency(0)
                              : (totalRoundOff > 0
                                  ? '+${formatCurrency(totalRoundOff)}'
                                  : '-${formatCurrency(totalRoundOff.abs())}'),
                          color: totalRoundOff > 0
                              ? AppConstants.posGreenDark
                              : (totalRoundOff < 0 ? const Color(0xFFDC2626) : null),
                          bold: true,
                        ),
                        if (totalNetSales > 0 || totalCollection > 0) ...[
                          _vDivider(),
                          _stripStat(
                            'Net Sales',
                            formatCurrency(totalNetSales),
                            bold: true,
                          ),
                          _vDivider(),
                          _stripStat(
                            'Total Collection',
                            formatCurrency(totalCollection),
                            bold: true,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _stripStat(String label, String value, {bool bold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 10.5,
              color: AppConstants.posTextLight,
              fontWeight: FontWeight.w500,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: color ?? AppConstants.posTextDark,
              fontFeatures: const [FontFeature.tabularFigures()],
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  Widget _buildShiftCard(CashShiftModel shift) {
    final isOpen = shift.isOpen;
    final isPrimary = shift.terminalType == TerminalModel.typePrimary;
    final disc = shift.discrepancy;

    Color badgeBg;
    Color badgeBorder;
    Color badgeFg;
    String badgeText;

    if (isOpen) {
      badgeBg = const Color(0xFFFEF3C7);
      badgeBorder = const Color(0xFFFDE68A);
      badgeFg = const Color(0xFFB45309);
      badgeText = 'Active Shift';
    } else if (shift.isBalanced) {
      badgeBg = AppConstants.posGreenLight;
      badgeBorder = AppConstants.posGreenBorder;
      badgeFg = AppConstants.posGreenDark;
      badgeText = 'Balanced';
    } else if (shift.isOver) {
      badgeBg = const Color(0xFFEFF6FF);
      badgeBorder = const Color(0xFFBFDBFE);
      badgeFg = const Color(0xFF1D4ED8);
      badgeText = 'Over +${formatCurrency(disc ?? 0)}';
    } else {
      badgeBg = const Color(0xFFFEE2E2);
      badgeBorder = const Color(0xFFFECACA);
      badgeFg = const Color(0xFFB91C1C);
      badgeText = 'Short -${formatCurrency((disc ?? 0).abs())}';
    }

    final openTime = _formatDateTime(shift.openedAt);
    final closeTime = shift.closedAt != null
        ? _formatDateTime(shift.closedAt!)
        : 'In Progress';

    final statItems = [
      _StatEntry('Opening Float', formatCurrency(shift.openingFloat)),
      _StatEntry('Cash In', formatCurrency(shift.totalCashIn)),
      _StatEntry('Cash Out', formatCurrency(shift.totalCashOut)),
      _StatEntry('Cash Sales', formatCurrency(shift.totalCashSales)),
      _StatEntry('Refunds', formatCurrency(shift.totalCashRefunds)),
      _StatEntry('Expected in Till', formatCurrency(shift.expectedCash), bold: true),
      _StatEntry(
        'Actual Counted',
        shift.actualCash != null ? formatCurrency(shift.actualCash!) : 'Not Closed',
        bold: true,
      ),
    ];

    if (shift.totalCreditsSales > 0) {
      statItems.add(_StatEntry('Credits', formatCurrency(shift.totalCreditsSales)));
    }
    if (shift.totalPointsSales > 0) {
      statItems.add(_StatEntry('Points', formatCurrency(shift.totalPointsSales)));
    }

    final netSales = shift.zReportNetSales;
    final totalColl = shift.zReportTotalCollection;
    if (shift.zReportRevenue != null || shift.roundOff != 0 || netSales > 0 || totalColl > 0) {
      final ro = shift.roundOff;
      final roStr = ro == 0
          ? formatCurrency(0)
          : (ro > 0 ? '+${formatCurrency(ro)}' : '-${formatCurrency(ro.abs())}');
      statItems.add(_StatEntry('Net Sales', formatCurrency(netSales), bold: true));
      statItems.add(_StatEntry('Round Off', roStr));
      statItems.add(_StatEntry('Total Collection', formatCurrency(totalColl), bold: true));
    }

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x06000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  'Shift #${shift.shiftNumber}',
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                isPrimary ? Icons.point_of_sale_rounded : Icons.tablet_mac_rounded,
                size: 16,
                color: isPrimary ? AppConstants.posGreenDark : const Color(0xFF1D4ED8),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '${shift.terminalName} (${shift.terminalType})',
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(color: badgeBorder),
                ),
                child: Text(
                  badgeText,
                  style: GoogleFonts.inter(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                    color: badgeFg,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Cashier & Timestamp details
          Wrap(
            spacing: 20,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.person_outline_rounded, size: 16, color: AppConstants.posTextLight),
                  const SizedBox(width: 6),
                  Text(
                    'Opened by: ${shift.openedByUsername} ($openTime)',
                    style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.lock_clock_outlined, size: 16, color: AppConstants.posTextLight),
                  const SizedBox(width: 6),
                  Text(
                    'Closed by: ${shift.closedByUsername ?? (isOpen ? "In Progress" : "Staff")} ($closeTime)',
                    style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Financial Breakdown Grid
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE5E7EB)),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth >= 700) {
                  return IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        for (int i = 0; i < statItems.length; i++) ...[
                          if (i > 0) _vDivider(),
                          _cardStat(
                            statItems[i].label,
                            statItems[i].value,
                            bold: statItems[i].bold,
                          ),
                        ],
                      ],
                    ),
                  );
                }

                final cols = constraints.maxWidth >= 460 ? 4 : 2;
                final cellWidth =
                    ((constraints.maxWidth - (cols - 1) * 12) / cols)
                        .clamp(100.0, 260.0);
                return Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  children: statItems
                      .map(
                        (item) => SizedBox(
                          width: cellWidth,
                          child: _cardStatTile(
                            item.label,
                            item.value,
                            bold: item.bold,
                          ),
                        ),
                      )
                      .toList(),
                );
              },
            ),
          ),
          const SizedBox(height: 16),

          // Actions Row
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 10,
              runSpacing: 8,
              children: [
                SizedBox(
                  height: 40,
                  child: OutlinedButton.icon(
                    onPressed: () => _showShiftBreakdownModal(shift),
                    icon: const Icon(Icons.visibility_outlined, size: 16),
                    label: Text(
                      'View Breakdown & Transactions',
                      style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppConstants.posTextDark,
                      side: const BorderSide(color: Color(0xFFD1D5DB)),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                    ),
                  ),
                ),
                _buildGreenReportPrintButton(
                  label: 'Reprint Z-Report',
                  enabled: true,
                  isPrinting: _printingZReportKeys.contains(_zReportPrintKey(shift.id)),
                  onPressed: () => _handlePrintZReport(shift),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cardStat(String label, String value, {bool bold = false}) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: _cardStatTile(label, value, bold: bold),
      ),
    );
  }

  Widget _cardStatTile(String label, String value, {bool bold = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.inter(
            fontSize: 10.5,
            color: AppConstants.posTextLight,
            fontWeight: FontWeight.w500,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
            color: AppConstants.posTextDark,
            fontFeatures: const [FontFeature.tabularFigures()],
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );
  }

  // ══════════════════════════════════════════════════════
  //  TAB 2: DAILY CONSOLIDATED REPORT
  // ══════════════════════════════════════════════════════

  Widget _buildDailyConsolidatedTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildDailyDateSelectorBar(),
          const SizedBox(height: 20),
          if (_isLoadingDaily)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: CircularProgressIndicator(color: AppConstants.posGreen)),
            )
          else if (_dailySummary == null || _dailyShifts.isEmpty)
            _buildEmptyState(
              _isDailySingleDay
                  ? 'No cash shift records found for this date.'
                  : 'No cash shift records found in this date range.',
            )
          else ...[
            _buildDailyKpiGrid(),
            const SizedBox(height: 24),
            _buildDailyTotalRefundsCard(),
            const SizedBox(height: 24),
            _buildDailyRevenueAndRoundOffSection(),
            const SizedBox(height: 24),
            _buildDailyShiftsTable(),
          ],
        ],
      ),
    );
  }

  Widget _buildDailyTotalRefundsCard() {
    if (_dailySummary == null) return const SizedBox.shrink();
    final s = _dailySummary!;
    final rawRefundBreakdown = s['refund_breakdown'];
    final breakdown = (rawRefundBreakdown as List?)?.whereType<Map>().toList() ?? <Map>[];
    final ordCnt = AppConstants.parseInt(s['total_refunded_orders']);
    final totalRefunds = AppConstants.parseDouble(s['total_refunds']);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Total Refunds — Daily Consolidated ($_dailyDateRangeLabel)',
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Total Refunded Orders: $ordCnt',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFFDC2626),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (breakdown.isEmpty && totalRefunds <= 0)
            Text(
              'No completed refunds recorded for this period.',
              style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            )
          else ...[
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: breakdown.map((pm) {
                final pmName = pm['payment_method']?.toString() ?? 'Cash';
                final cnt = AppConstants.parseInt(
                  pm['refunded_order_count'] ?? pm['order_count'] ?? pm['refund_count'],
                );
                final amt = AppConstants.parseDouble(
                  pm['total_amount'] ?? pm['refund_amount'],
                );
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        pmName,
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF991B1B),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${formatCurrency(amt)} ($cnt order${cnt == 1 ? '' : 's'})',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFFDC2626),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            Text(
              'Total Refund Amount: ${formatCurrency(totalRefunds)}',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDailyRevenueAndRoundOffSection() {
    if (_dailySummary == null) return const SizedBox.shrink();
    final rawZRev = _dailySummary!['z_report_revenue'];
    final Map<String, dynamic> zRev = rawZRev is Map
        ? Map<String, dynamic>.from(rawZRev)
        : <String, dynamic>{
            'gross_sales': _dailySummary!['total_gross_sales'] ?? _dailySummary!['gross_sales'],
            'discount': _dailySummary!['discount'],
            'coupons': _dailySummary!['coupons'],
            'gst': _dailySummary!['gst'],
            'product_based_tax': _dailySummary!['product_based_tax'],
            'tax_breakdown': _dailySummary!['tax_breakdown'],
            'credits': _dailySummary!['credits'] ?? _dailySummary!['total_credits_sales'],
            'points': _dailySummary!['points'] ?? _dailySummary!['total_points_sales'],
            'round_off': _dailySummary!['round_off'],
            'round_up': _dailySummary!['round_up'],
            'round_down': _dailySummary!['round_down'],
            'net_sales': _dailySummary!['total_net_sales'] ?? _dailySummary!['net_sales'],
            'total_collection': _dailySummary!['total_collection'],
          };

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      padding: const EdgeInsets.all(20),
      child: _RevenueAndRoundOffBreakdownSection(
        rev: zRev,
        title: 'Consolidated Revenue & Round-Off for $_dailyDateRangeLabel',
      ),
    );
  }

  Widget _buildDailyDateSelectorBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 12,
          children: [
            _buildDailyDateRangeField(),
            _buildGreenReportPrintButton(
              label: 'Print Daily Consolidated Report',
              enabled: _dailySummary != null && _dailyShifts.isNotEmpty,
              isPrinting: _isPrintingDaily,
              onPressed: _handlePrintDailyConsolidated,
              height: 46,
              horizontalPadding: 18,
              borderRadius: 10,
              iconSize: 17,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDailyKpiGrid() {
    final s = _dailySummary ?? {};
    final totalShifts = _dailyShifts.length;
    final closedCount = _dailyShifts.where((e) => e is Map && e['status'] == 'Closed').length;
    final openCount = _dailyShifts.where((e) => e is Map && e['status'] == 'Open').length;
    final totalFloat = AppConstants.parseDouble(s['total_opening_float']);
    final totalCashIn = AppConstants.parseDouble(s['total_cash_in']);
    final totalCashOut = AppConstants.parseDouble(s['total_cash_out']);
    final totalSales = AppConstants.parseDouble(s['total_cash_sales']);
    final totalRefunds = AppConstants.parseDouble(s['total_cash_refunds']);
    final totalExpected = AppConstants.parseDouble(s['total_expected_cash']);
    final totalActual = AppConstants.parseDouble(s['total_actual_cash']);
    final totalDisc = AppConstants.parseDouble(s['total_discrepancy']);

    return LayoutBuilder(
      builder: (context, constraints) {
        final crossCount = constraints.maxWidth >= 960
            ? 4
            : (constraints.maxWidth >= 540 ? 2 : 1);
        return GridView(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossCount,
            crossAxisSpacing: 14,
            mainAxisSpacing: 14,
            mainAxisExtent: 102,
          ),
          children: [
            _kpiCard(
              title: 'Total Shifts',
              value: '$totalShifts',
              subtitle: '$closedCount closed, $openCount active',
              icon: Icons.layers_rounded,
              color: const Color(0xFF4F46E5),
            ),
            _kpiCard(
              title: 'Total Opening Floats',
              value: formatCurrency(totalFloat),
              subtitle: 'Initial till capital',
              icon: Icons.savings_rounded,
              color: const Color(0xFF0D9488),
            ),
            _kpiCard(
              title: 'Total Cash Sales',
              value: formatCurrency(totalSales),
              subtitle: 'Gross physical cash intake',
              icon: Icons.trending_up_rounded,
              color: AppConstants.posGreen,
            ),
            _kpiCard(
              title: 'Total Cash Refunds',
              value: formatCurrency(totalRefunds),
              subtitle: 'Refunded from cash drawer',
              icon: Icons.assignment_return_rounded,
              color: const Color(0xFFDC2626),
            ),
            _kpiCard(
              title: 'Cash In / Out (Net)',
              value: formatCurrency(totalCashIn - totalCashOut),
              subtitle: 'In: ${formatCurrency(totalCashIn)}  |  Out: ${formatCurrency(totalCashOut)}',
              icon: Icons.swap_horiz_rounded,
              color: const Color(0xFFD97706),
            ),
            _kpiCard(
              title: 'Net Expected Cash',
              value: formatCurrency(totalExpected),
              subtitle: 'Expected across all registers',
              icon: Icons.calculate_rounded,
              color: const Color(0xFF1E293B),
            ),
            _kpiCard(
              title: 'Total Counted Cash',
              value: formatCurrency(totalActual),
              subtitle: 'Physical audited count',
              icon: Icons.verified_user_rounded,
              color: const Color(0xFF0284C7),
            ),
            _kpiCard(
              title: 'Daily Variance / Discrepancy',
              value: totalDisc.abs() < 0.01
                  ? 'Balanced (₹0.00)'
                  : (totalDisc > 0 ? '+${formatCurrency(totalDisc)}' : '-${formatCurrency(totalDisc.abs())}'),
              subtitle: totalDisc.abs() < 0.01
                  ? 'All drawers strictly balanced'
                  : (totalDisc > 0 ? 'Surplus in drawers' : 'Shortage in drawers'),
              icon: totalDisc.abs() < 0.01 ? Icons.check_circle_outline_rounded : Icons.warning_amber_rounded,
              color: totalDisc.abs() < 0.01
                  ? AppConstants.posGreen
                  : (totalDisc > 0 ? const Color(0xFF2563EB) : const Color(0xFFDC2626)),
            ),
          ],
        );
      },
    );
  }

  Widget _kpiCard({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x04000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posTextLight,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 3),
                Text(
                  value,
                  style: GoogleFonts.inter(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: GoogleFonts.inter(fontSize: 10.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDailyShiftsTable() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Shift Breakdown for $_dailyDateRangeLabel',
                    style: GoogleFonts.inter(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${_dailyShifts.length} Shift${_dailyShifts.length == 1 ? '' : 's'}',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE5E7EB)),
          ClipRRect(
            borderRadius: const BorderRadius.vertical(bottom: Radius.circular(13)),
            child: LayoutBuilder(
              builder: (_, constraints) {
                const minWidth = 780.0;
                final tableWidth = constraints.maxWidth < minWidth ? minWidth : constraints.maxWidth;
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: tableWidth,
                    child: Table(
                      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                      columnWidths: const {
                        0: FlexColumnWidth(1.2),
                        1: FlexColumnWidth(1.2),
                        2: FlexColumnWidth(1.4),
                        3: FlexColumnWidth(1.0),
                        4: FlexColumnWidth(1.1),
                        5: FlexColumnWidth(1.1),
                        6: FlexColumnWidth(1.1),
                        7: FlexColumnWidth(1.2),
                      },
                      children: [
                        TableRow(
                          decoration: const BoxDecoration(color: Color(0xFFF9FAFB)),
                          children: [
                            _tblHead('SHIFT #'),
                            _tblHead('TERMINAL'),
                            _tblHead('CASHIERS'),
                            _tblHead('STATUS'),
                            _tblHead('EXPECTED', alignRight: true),
                            _tblHead('ACTUAL', alignRight: true),
                            _tblHead('VARIANCE', alignRight: true),
                            _tblHead('ACTIONS', alignRight: true),
                          ],
                        ),
                        ..._dailyShifts.whereType<Map>().map((s) {
                          final sNum = s['shift_number']?.toString() ?? '-';
                          final term = s['terminal_name']?.toString() ?? 'Primary';
                          final opener = s['opened_by_username']?.toString() ?? 'Staff';
                          final closer = s['closed_by_username']?.toString() ??
                              (s['status'] == 'Open' ? 'Active' : 'Staff');
                          final status = s['status']?.toString() ?? 'Closed';
                          final exp = AppConstants.parseDouble(s['expected_cash']);
                          final act = _parseNullableDouble(s['actual_cash']);
                          final disc = _parseNullableDouble(s['discrepancy']);

                          return TableRow(
                            decoration: const BoxDecoration(
                              border: Border(top: BorderSide(color: Color(0xFFF3F4F6))),
                            ),
                            children: [
                              _tblCell(sNum, bold: true),
                              _tblCell(term),
                              _tblCell('$opener → $closer'),
                              _tblStatus(status),
                              _tblCell(formatCurrency(exp), alignRight: true),
                              _tblCell(act != null ? formatCurrency(act) : '-', alignRight: true),
                              _tblVariance(disc, status, alignRight: true),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                child: Align(
                                  alignment: Alignment.centerRight,
                                  child: Wrap(
                                    spacing: 4,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.visibility_outlined, size: 18, color: AppConstants.posTextDark),
                                        tooltip: 'View Shift Breakdown & Transactions',
                                        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                                        padding: EdgeInsets.zero,
                                        onPressed: () {
                                          final shiftModel = CashShiftModel.fromJson(Map<String, dynamic>.from(s));
                                          _showShiftBreakdownModal(shiftModel);
                                        },
                                      ),
                                      _buildPrintIconButton(
                                        tooltip: 'Reprint Z-Report',
                                        isPrinting: _printingZReportKeys.contains(
                                          _zReportPrintKey(AppConstants.parseInt(s['id'])),
                                        ),
                                        onPressed: () => _handlePrintZReport(
                                          CashShiftModel.fromJson(Map<String, dynamic>.from(s)),
                                        ),
                                      ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                        }),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _tblHead(String label, {bool alignRight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Text(
        label,
        textAlign: alignRight ? TextAlign.right : TextAlign.left,
        style: GoogleFonts.inter(fontSize: 11, fontWeight: FontWeight.w700, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  Widget _tblCell(String value, {bool bold = false, bool alignRight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      child: Text(
        value,
        textAlign: alignRight ? TextAlign.right : TextAlign.left,
        style: GoogleFonts.inter(
          fontSize: 12.5,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
          color: AppConstants.posTextDark,
          fontFeatures: const [FontFeature.tabularFigures()],
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  Widget _tblStatus(String status) {
    final isOpen = status == 'Open';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: isOpen ? const Color(0xFFFEF3C7) : const Color(0xFFF3F4F6),
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(
            status,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: isOpen ? const Color(0xFFB45309) : AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ),
    );
  }

  Widget _tblVariance(double? disc, String status, {bool alignRight = false}) {
    if (status == 'Open') {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Text(
          'Active',
          textAlign: alignRight ? TextAlign.right : TextAlign.left,
          style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFFD97706), fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      );
    }

    if (disc == null) return _tblCell('-', alignRight: alignRight);

    final isBalanced = disc.abs() < 0.01;
    final isOver = disc > 0;
    final text = isBalanced ? 'Balanced' : (isOver ? '+${formatCurrency(disc)}' : '-${formatCurrency(disc.abs())}');
    final color = isBalanced ? AppConstants.posGreen : (isOver ? const Color(0xFF2563EB) : const Color(0xFFDC2626));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      child: Text(
        text,
        textAlign: alignRight ? TextAlign.right : TextAlign.left,
        style: GoogleFonts.inter(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  Widget _buildEmptyState(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.inbox_rounded, size: 48, color: Color(0xFFD1D5DB)),
            const SizedBox(height: 12),
            Text(
              message,
              style: GoogleFonts.inter(fontSize: 14, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _vDivider() {
    return Container(
      width: 1,
      height: 24,
      color: const Color(0xFFE5E7EB),
      margin: const EdgeInsets.symmetric(horizontal: 4),
    );
  }

  // ══════════════════════════════════════════════════════
  //  TAB 3: TERMINAL SHIFT REPORT
  // ══════════════════════════════════════════════════════

  String _formatRawDateTime(dynamic raw) {
    if (raw == null) return '-';
    final s = raw.toString().trim();
    if (s.isEmpty) return '-';
    final parsed = DateTime.tryParse(s);
    if (parsed != null) {
      final hasZone = s.endsWith('Z') || RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(s);
      return _formatDateTime(hasZone ? parsed.toLocal() : parsed);
    }
    return s.length >= 16 ? s.substring(0, 16) : s;
  }

  Widget _buildTerminalTypeBadge(String terminalType) {
    final isPrimary = terminalType == TerminalModel.typePrimary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: isPrimary ? AppConstants.posGreenLight : const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isPrimary ? AppConstants.posGreenBorder : const Color(0xFFBFDBFE),
        ),
      ),
      child: Text(
        terminalType,
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: isPrimary ? AppConstants.posGreenDark : const Color(0xFF1D4ED8),
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  Widget _buildTerminalShiftReportTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTerminalDateAndFilterBar(),
          const SizedBox(height: 18),
          if (_isLoadingTerminalReport)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: CircularProgressIndicator(color: AppConstants.posGreen)),
            )
          else if (_terminalReportError != null)
            _buildEmptyState(_terminalReportError!)
          else if (_terminalReports.isEmpty)
            _buildEmptyState('No Primary or Subterminals found for this business.')
          else ...[
            _buildTerminalSelectorStrip(),
            const SizedBox(height: 22),
            if (_selectedReportTerminalId == null)
              _buildAllTerminalsOverview()
            else
              _buildSelectedTerminalReport(),
          ],
        ],
      ),
    );
  }

  Widget _buildTerminalDateAndFilterBar() {
    final validSelectedTerminalId = (_selectedReportTerminalId == null ||
            _terminalReports.any((t) =>
                AppConstants.parseInt(t['terminal_id']) ==
                _selectedReportTerminalId))
        ? _selectedReportTerminalId
        : null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _buildTerminalDateRangeField(),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_terminalReports.isNotEmpty)
                  AppDropdown<int?>(
                    value: validSelectedTerminalId,
                    width: 245,
                    hint: 'All Terminals',
                    icon: Icons.devices_rounded,
                    searchable: _terminalReports.length > 5,
                    searchHint: 'Search terminal…',
                    items: [
                      AppDropdownItem<int?>(
                        value: null,
                        label: 'All Terminals',
                        trailing: '${_terminalReports.length} total',
                      ),
                      ..._terminalReports.map((t) {
                        final tid = AppConstants.parseInt(t['terminal_id']);
                        final tName = t['terminal_name']?.toString() ?? 'Terminal';
                        final tType = t['terminal_type']?.toString() ?? 'Sub';
                        return AppDropdownItem<int?>(
                          value: tid,
                          label: tName,
                          trailing: tType,
                        );
                      }),
                    ],
                    onChanged: _selectReportTerminal,
                  ),
                if (_selectedReportTerminalId != null)
                  SizedBox(
                    height: 46,
                    child: OutlinedButton.icon(
                      onPressed: () => _selectReportTerminal(null),
                      icon: const Icon(Icons.layers_clear_rounded, size: 16),
                      label: Text(
                        'All Terminals',
                        style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppConstants.posTextDark,
                        side: const BorderSide(color: Color(0xFFD1D5DB)),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                Tooltip(
                  message: 'Refresh Terminal Shift Report',
                  child: InkWell(
                    onTap: _fetchTerminalShiftReport,
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: AppConstants.posGreenLight,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppConstants.posGreenBorder),
                      ),
                      child: const Icon(
                        Icons.refresh_rounded,
                        size: 20,
                        color: AppConstants.posGreenDark,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTerminalSelectorStrip() {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        // All Terminals Pill Card
        InkWell(
          onTap: () => _selectReportTerminal(null),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            constraints: const BoxConstraints(minWidth: 215, maxWidth: 270, minHeight: 96),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: _selectedReportTerminalId == null ? AppConstants.posGreenLight : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _selectedReportTerminalId == null
                    ? AppConstants.posGreen
                    : const Color(0xFFE5E7EB),
                width: _selectedReportTerminalId == null ? 1.8 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.apps_rounded,
                      size: 18,
                      color: _selectedReportTerminalId == null
                          ? AppConstants.posGreenDark
                          : AppConstants.posTextMedium,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'All Terminals',
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${_terminalReports.length} Primary & Subterminals',
                      style: GoogleFonts.inter(fontSize: 11.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Separate shift reports',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posGreenDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        // Individual Terminal Cards (Primary + All Subterminals)
        ..._terminalReports.map((term) {
          final tid = AppConstants.parseInt(term['terminal_id']);
          final tName = term['terminal_name']?.toString() ?? 'Terminal';
          final tType = term['terminal_type']?.toString() ?? 'Sub';
          final isSelected = _selectedReportTerminalId == tid;
          final rawSum = term['summary'];
          final sum = rawSum is Map ? Map<String, dynamic>.from(rawSum) : <String, dynamic>{};
          final ordCnt = AppConstants.parseInt(sum['order_count']);
          final grossSales = AppConstants.parseDouble(sum['gross_sales']);
          final expCash = AppConstants.parseDouble(sum['expected_cash']);

          return InkWell(
            onTap: () => _selectReportTerminal(tid),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              constraints: const BoxConstraints(minWidth: 215, maxWidth: 280, minHeight: 96),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: isSelected ? AppConstants.posGreenLight : Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isSelected ? AppConstants.posGreen : const Color(0xFFE5E7EB),
                  width: isSelected ? 1.8 : 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        tType == TerminalModel.typePrimary
                            ? Icons.point_of_sale_rounded
                            : Icons.tablet_mac_rounded,
                        size: 18,
                        color: isSelected ? AppConstants.posGreenDark : AppConstants.posTextDark,
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          tName,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      const SizedBox(width: 8),
                      _buildTerminalTypeBadge(tType),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Orders: $ordCnt  •  Sales: ${formatCurrency(grossSales)}',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posTextMedium,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Expected Cash: ${formatCurrency(expCash)}',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posGreenDark,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildAllTerminalsOverview() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Separate Shift Reports by Terminal ($_terminalDateRangeLabel)',
          style: GoogleFonts.inter(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 14),
        ..._terminalReports.map((term) => Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: _buildTerminalOverviewCard(term),
            )),
      ],
    );
  }

  Widget _buildTerminalOverviewCard(Map<String, dynamic> term) {
    final tid = AppConstants.parseInt(term['terminal_id']);
    final tName = term['terminal_name']?.toString() ?? 'Terminal';
    final tCode = term['terminal_code']?.toString() ?? '';
    final tType = term['terminal_type']?.toString() ?? 'Sub';
    final status = term['status']?.toString() ?? 'Active';
    final rawSum = term['summary'];
    final sum = rawSum is Map ? Map<String, dynamic>.from(rawSum) : <String, dynamic>{};
    final rawShifts = term['shifts'];
    final termShifts = rawShifts is List ? rawShifts.whereType<Map>().toList() : <Map>[];
    final breakdown = (sum['payment_breakdown'] as List?)?.whereType<Map>().toList() ?? <Map>[];

    final ordCnt = AppConstants.parseInt(sum['order_count']);
    final openingFloat = AppConstants.parseDouble(sum['opening_float']);
    final cashIn = AppConstants.parseDouble(sum['cash_in']);
    final cashOut = AppConstants.parseDouble(sum['cash_out']);
    final cashSales = AppConstants.parseDouble(sum['cash_sales']);
    final nonCashSales = AppConstants.parseDouble(sum['non_cash_sales']);
    final refunds = AppConstants.parseDouble(sum['total_refunds']);
    final expectedCash = AppConstants.parseDouble(sum['expected_cash']);
    final grossSales = AppConstants.parseDouble(sum['gross_sales']);
    final roundOff = AppConstants.parseDouble(sum['round_off']);
    final rawZRev = sum['z_report_revenue'] is Map
        ? Map<String, dynamic>.from(sum['z_report_revenue'] as Map)
        : <String, dynamic>{
            'gross_sales': grossSales,
            'net_sales': sum['net_sales'],
            'round_off': roundOff,
            'total_collection': sum['total_collection'],
          };
    final salesTotals = _SalesRevenueTotals.fromMap(rawZRev, fallbackSummary: sum);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x05000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          LayoutBuilder(
            builder: (context, constraints) {
              final titleRow = Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: tType == TerminalModel.typePrimary
                          ? AppConstants.posGreenLight
                          : const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      tType == TerminalModel.typePrimary
                          ? Icons.point_of_sale_rounded
                          : Icons.tablet_mac_rounded,
                      color: tType == TerminalModel.typePrimary
                          ? AppConstants.posGreenDark
                          : const Color(0xFF1D4ED8),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              tName,
                              style: GoogleFonts.inter(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            _buildTerminalTypeBadge(tType),
                            if (status != 'Active')
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF3F4F6),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  status,
                                  style: GoogleFonts.inter(fontSize: 10.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Code: $tCode • $ordCnt Order${ordCnt == 1 ? '' : 's'}',
                          style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              );

              final filterBtn = SizedBox(
                height: 38,
                child: OutlinedButton.icon(
                  onPressed: () => _selectReportTerminal(tid),
                  icon: const Icon(Icons.filter_list_rounded, size: 16),
                  label: Text(
                    'Filter to Terminal',
                    style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppConstants.posGreenDark,
                    side: const BorderSide(color: AppConstants.posGreenBorder),
                    backgroundColor: AppConstants.posGreenLight,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                  ),
                ),
              );

              if (constraints.maxWidth < 520) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleRow,
                    const SizedBox(height: 12),
                    Align(alignment: Alignment.centerRight, child: filterBtn),
                  ],
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: titleRow),
                  const SizedBox(width: 12),
                  filterBtn,
                ],
              );
            },
          ),
          const SizedBox(height: 14),

          // Terminal Financial Strip
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE5E7EB)),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: constraints.maxWidth),
                    child: IntrinsicHeight(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          _terminalMetricCell('Opening Float', formatCurrency(openingFloat)),
                          _vDivider(),
                          _terminalMetricCell('Cash In / Out', '+${formatCurrency(cashIn)} / -${formatCurrency(cashOut)}'),
                          _vDivider(),
                          _terminalMetricCell('Cash Sales', formatCurrency(cashSales)),
                          _vDivider(),
                          _terminalMetricCell('Non-Cash Sales', formatCurrency(nonCashSales)),
                          _vDivider(),
                          _terminalMetricCell('Refunds', formatCurrency(refunds)),
                          _vDivider(),
                          _terminalMetricCell('Expected Cash', formatCurrency(expectedCash), bold: true),
                          _vDivider(),
                          _terminalMetricCell('Gross Sales', formatCurrency(salesTotals.grossSales), bold: true),
                          _vDivider(),
                          _terminalMetricCell('Net Sales', formatCurrency(salesTotals.netSales), bold: true),
                          _vDivider(),
                          _terminalMetricCell(
                            'Round Off',
                            salesTotals.roundOff == 0
                                ? formatCurrency(0)
                                : (salesTotals.roundOff > 0 ? '+${formatCurrency(salesTotals.roundOff)}' : '-${formatCurrency(salesTotals.roundOff.abs())}'),
                            color: salesTotals.roundOff > 0
                                ? AppConstants.posGreenDark
                                : (salesTotals.roundOff < 0 ? const Color(0xFFDC2626) : null),
                            bold: true,
                          ),
                          _vDivider(),
                          _terminalMetricCell(
                            'Total Collection',
                            formatCurrency(salesTotals.totalCollection),
                            bold: true,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),

          if (breakdown.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: breakdown.map((pm) {
                final pmName = pm['payment_method']?.toString() ?? 'Cash';
                final cnt = AppConstants.parseInt(pm['order_count']);
                final amt = AppConstants.parseDouble(pm['total_amount']);
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '$pmName ($cnt): ${formatCurrency(amt)}',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppConstants.posTextDark,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                );
              }).toList(),
            ),
          ],

          const SizedBox(height: 14),
          if (termShifts.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: Text(
                _isTerminalSingleDay
                    ? 'No shift sessions opened on $_terminalStartDateStr.'
                    : 'No shift sessions opened between $_terminalStartDateStr and $_terminalEndDateStr.',
                style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            )
          else
            _buildTerminalShiftsListTable(
              termShifts,
              terminalId: tid,
              terminalName: tName,
              terminalType: tType,
            ),
        ],
      ),
    );
  }

  Widget _terminalMetricCell(String label, String value, {bool bold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(fontSize: 10.5, color: AppConstants.posTextLight, fontWeight: FontWeight.w500).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: color ?? AppConstants.posTextDark,
              fontFeatures: const [FontFeature.tabularFigures()],
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedTerminalReport() {
    final detail = _selectedTerminalDetail;
    if (detail == null) {
      return _buildEmptyState('Selected terminal data is unavailable.');
    }

    final tid = AppConstants.parseInt(detail['terminal_id']);
    final tName = detail['terminal_name']?.toString() ?? 'Terminal';
    final tCode = detail['terminal_code']?.toString() ?? '';
    final tType = detail['terminal_type']?.toString() ?? 'Sub';
    final rawSum = detail['summary'];
    final sum = rawSum is Map ? Map<String, dynamic>.from(rawSum) : <String, dynamic>{};

    final shiftCount = AppConstants.parseInt(sum['shift_count']);
    final evalCount = AppConstants.parseInt(sum['evaluated_shifts_count']);
    final ordCount = AppConstants.parseInt(sum['order_count']);
    final cashOrdCnt = AppConstants.parseInt(sum['cash_order_count']);
    final nonCashOrdCnt = AppConstants.parseInt(sum['non_cash_order_count']);
    final openingFloat = AppConstants.parseDouble(sum['opening_float']);
    final cashIn = AppConstants.parseDouble(sum['cash_in']);
    final cashOut = AppConstants.parseDouble(sum['cash_out']);
    final cashSales = AppConstants.parseDouble(sum['cash_sales']);
    final nonCashSales = AppConstants.parseDouble(sum['non_cash_sales']);
    final refunds = AppConstants.parseDouble(sum['total_refunds']);
    final refCount = AppConstants.parseInt(sum['refund_count']);
    final expectedCash = AppConstants.parseDouble(sum['expected_cash']);
    final rawZRev = sum['z_report_revenue'] is Map
        ? Map<String, dynamic>.from(sum['z_report_revenue'] as Map)
        : <String, dynamic>{
            'gross_sales': sum['gross_sales'],
            'net_sales': sum['net_sales'],
            'round_off': sum['round_off'],
            'total_collection': sum['total_collection'],
          };
    final salesTotals = _SalesRevenueTotals.fromMap(rawZRev, fallbackSummary: sum);
    final grossSales = salesTotals.grossSales;
    final netSales = salesTotals.netSales;
    final breakdown = (sum['payment_breakdown'] as List?)?.whereType<Map>().toList() ?? <Map>[];
    final termShifts = _selectedTerminalShifts.whereType<Map>().toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Banner
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppConstants.posGreenBorder),
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final titleRow = Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      tType == TerminalModel.typePrimary
                          ? Icons.point_of_sale_rounded
                          : Icons.tablet_mac_rounded,
                      color: AppConstants.posGreenDark,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              tName,
                              style: GoogleFonts.inter(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            _buildTerminalTypeBadge(tType),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Showing strictly filtered shift details, payments & transactions for $tName ($tCode)',
                          style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ],
              );

              final backBtn = SizedBox(
                height: 40,
                child: OutlinedButton.icon(
                  onPressed: () => _selectReportTerminal(null),
                  icon: const Icon(Icons.arrow_back_rounded, size: 16),
                  label: Text(
                    'Back to All Terminals',
                    style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppConstants.posTextDark,
                    side: const BorderSide(color: Color(0xFFD1D5DB)),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                  ),
                ),
              );

              if (constraints.maxWidth < 580) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    titleRow,
                    const SizedBox(height: 12),
                    Align(alignment: Alignment.centerRight, child: backBtn),
                  ],
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: titleRow),
                  const SizedBox(width: 14),
                  backBtn,
                ],
              );
            },
          ),
        ),
        const SizedBox(height: 18),

        // KPI Grid strictly for selected terminal
        LayoutBuilder(
          builder: (context, constraints) {
            final crossCount = constraints.maxWidth >= 960
                ? 4
                : (constraints.maxWidth >= 540 ? 2 : 1);
            return GridView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: crossCount,
                crossAxisSpacing: 14,
                mainAxisSpacing: 14,
                mainAxisExtent: 102,
              ),
              children: [
                _kpiCard(
                  title: 'Terminal Orders',
                  value: '$ordCount',
                  subtitle: '$shiftCount active shift${shiftCount == 1 ? '' : 's'} of $evalCount',
                  icon: Icons.receipt_rounded,
                  color: const Color(0xFF4F46E5),
                ),
                _kpiCard(
                  title: 'Opening Float',
                  value: formatCurrency(openingFloat),
                  subtitle: tType == TerminalModel.typePrimary
                      ? 'Assigned to Primary till'
                      : 'Subterminal (shared drawer)',
                  icon: Icons.savings_rounded,
                  color: const Color(0xFF0D9488),
                ),
                _kpiCard(
                  title: 'Terminal Cash Sales',
                  value: formatCurrency(cashSales),
                  subtitle: '$cashOrdCnt cash order${cashOrdCnt == 1 ? '' : 's'}',
                  icon: Icons.payments_rounded,
                  color: AppConstants.posGreen,
                ),
                _kpiCard(
                  title: 'Terminal Non-Cash Sales',
                  value: formatCurrency(nonCashSales),
                  subtitle: '$nonCashOrdCnt non-cash order${nonCashOrdCnt == 1 ? '' : 's'}',
                  icon: Icons.credit_card_rounded,
                  color: const Color(0xFF0284C7),
                ),
                _kpiCard(
                  title: 'Cash In / Out (Net)',
                  value: formatCurrency(cashIn - cashOut),
                  subtitle: 'In: ${formatCurrency(cashIn)}  |  Out: ${formatCurrency(cashOut)}',
                  icon: Icons.swap_horiz_rounded,
                  color: const Color(0xFFD97706),
                ),
                _kpiCard(
                  title: 'Terminal Refunds',
                  value: formatCurrency(refunds),
                  subtitle: '$refCount refund${refCount == 1 ? '' : 's'} processed',
                  icon: Icons.assignment_return_rounded,
                  color: const Color(0xFFDC2626),
                ),
                _kpiCard(
                  title: 'Expected Cash',
                  value: formatCurrency(expectedCash),
                  subtitle: 'Terminal net cash contribution',
                  icon: Icons.calculate_rounded,
                  color: const Color(0xFF1E293B),
                ),
                _kpiCard(
                  title: 'Gross / Net Sales',
                  value: formatCurrency(netSales),
                  subtitle: 'Gross: ${formatCurrency(grossSales)}  |  Coll: ${formatCurrency(salesTotals.totalCollection)}',
                  icon: Icons.trending_up_rounded,
                  color: AppConstants.posGreenDark,
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 20),

        // Payment Methods Breakdown Card
        _buildSelectedTerminalPaymentBreakdownCard(tName, breakdown),
        const SizedBox(height: 20),

        // Total Refunds Section (strictly below Payment Methods)
        _buildSelectedTerminalRefundsCard(tName, sum),
        const SizedBox(height: 20),

        // Terminal Revenue & Round-Off Breakdown
        _buildSelectedTerminalRevenueSection(tName, sum),
        const SizedBox(height: 20),

        // Terminal Shift Details Table (with View Details -> Terminal Z-Report)
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE5E7EB)),
          ),
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Shift Details for $tName ($_terminalDateRangeLabel)',
                style: GoogleFonts.inter(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 14),
              if (termShifts.isEmpty)
                _buildEmptyState(
                  _isTerminalSingleDay
                      ? 'No shifts opened on $_terminalStartDateStr for $tName.'
                      : 'No shifts opened between $_terminalStartDateStr and $_terminalEndDateStr for $tName.',
                )
              else
                _buildTerminalShiftsListTable(
                  termShifts,
                  terminalId: tid,
                  terminalName: tName,
                  terminalType: tType,
                ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // Cash Drawer Movements strictly for this terminal
        _buildSelectedTerminalTransactionsSection(tName),
        const SizedBox(height: 20),

        // Order Transactions strictly for this terminal
        _buildSelectedTerminalOrdersSection(tName),

        if (_selectedTerminalRefunds.isNotEmpty) ...[
          const SizedBox(height: 20),
          _buildSelectedTerminalRefundsSection(tName),
        ],
      ],
    );
  }

  Widget _buildSelectedTerminalRevenueSection(String terminalName, Map<String, dynamic> sum) {
    final rawZRev = sum['z_report_revenue'];
    final Map<String, dynamic> zRev = rawZRev is Map
        ? Map<String, dynamic>.from(rawZRev)
        : <String, dynamic>{
            'gross_sales': sum['gross_sales'],
            'discount': sum['discount'],
            'coupons': sum['coupons'],
            'gst': sum['gst'],
            'product_based_tax': sum['product_based_tax'],
            'tax_breakdown': sum['tax_breakdown'],
            'credits': sum['credits'] ?? sum['total_credits_sales'],
            'points': sum['points'] ?? sum['total_points_sales'],
            'round_off': sum['round_off'],
            'round_up': sum['round_up'],
            'round_down': sum['round_down'],
            'net_sales': sum['net_sales'],
            'total_collection': sum['total_collection'],
          };

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      padding: const EdgeInsets.all(20),
      child: _RevenueAndRoundOffBreakdownSection(
        rev: zRev,
        title: 'Terminal Revenue & Round-Off — $terminalName ($_terminalDateRangeLabel)',
      ),
    );
  }

  Widget _buildSelectedTerminalPaymentBreakdownCard(
    String terminalName,
    List<Map> breakdown,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Payment Breakdown — $terminalName',
            style: GoogleFonts.inter(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 12),
          if (breakdown.isEmpty)
            Text(
              _isTerminalSingleDay
                  ? 'No completed payments recorded on $terminalName for this date.'
                  : 'No completed payments recorded on $terminalName in this date range.',
              style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            )
          else
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: breakdown.map((pm) {
                final pmName = pm['payment_method']?.toString() ?? 'Cash';
                final cnt = AppConstants.parseInt(pm['order_count']);
                final amt = AppConstants.parseDouble(pm['total_amount']);
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE5E7EB)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        pmName,
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${formatCurrency(amt)} ($cnt order${cnt == 1 ? '' : 's'})',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posTextDark,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }

  Widget _buildSelectedTerminalRefundsCard(
    String terminalName,
    Map sum,
  ) {
    final rawRefundBreakdown = sum['refund_breakdown'];
    final breakdown = (rawRefundBreakdown as List?)?.whereType<Map>().toList() ?? <Map>[];
    final ordCnt = AppConstants.parseInt(sum['total_refunded_orders']);
    final totalRefunds = AppConstants.parseDouble(sum['total_refunds']);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Total Refunds — $terminalName',
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Total Refunded Orders: $ordCnt',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFFDC2626),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (breakdown.isEmpty && totalRefunds <= 0)
            Text(
              _isTerminalSingleDay
                  ? 'No completed refunds recorded on $terminalName for this date.'
                  : 'No completed refunds recorded on $terminalName in this date range.',
              style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            )
          else ...[
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: breakdown.map((pm) {
                final pmName = pm['payment_method']?.toString() ?? 'Cash';
                final cnt = AppConstants.parseInt(
                  pm['refunded_order_count'] ?? pm['order_count'] ?? pm['refund_count'],
                );
                final amt = AppConstants.parseDouble(
                  pm['total_amount'] ?? pm['refund_amount'],
                );
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        pmName,
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF991B1B),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${formatCurrency(amt)} ($cnt order${cnt == 1 ? '' : 's'})',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFFDC2626),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 12),
            Text(
              'Total Refund Amount: ${formatCurrency(totalRefunds)}',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTerminalShiftsListTable(
    List<Map> termShifts, {
    required int terminalId,
    required String terminalName,
    required String terminalType,
  }) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const minWidth = 740.0;
            final tableWidth = constraints.maxWidth < minWidth ? minWidth : constraints.maxWidth;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: tableWidth,
                child: Table(
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  columnWidths: const {
                    0: FlexColumnWidth(1.3),
                    1: FlexColumnWidth(0.9),
                    2: FlexColumnWidth(0.8),
                    3: FlexColumnWidth(1.0),
                    4: FlexColumnWidth(1.0),
                    5: FlexColumnWidth(1.1),
                    6: FlexColumnWidth(1.6),
                  },
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(color: Color(0xFFF9FAFB)),
                      children: [
                        _tblHead('SHIFT #'),
                        _tblHead('STATUS'),
                        _tblHead('ORDERS', alignRight: true),
                        _tblHead('CASH SALES', alignRight: true),
                        _tblHead('NON-CASH', alignRight: true),
                        _tblHead('EXPECTED CASH', alignRight: true),
                        _tblHead('ACTIONS', alignRight: true),
                      ],
                    ),
                    ...termShifts.map((s) {
                      final shiftMap = Map<String, dynamic>.from(s);
                      final shiftModel = CashShiftModel.fromJson(shiftMap);
                      final nonCash = shiftModel.totalCardSales +
                          shiftModel.totalUpiSales +
                          shiftModel.totalCreditsSales +
                          shiftModel.totalPointsSales +
                          shiftModel.totalOtherSales;
                      final ordCount = AppConstants.parseInt(shiftMap['total_order_count']);

                      return TableRow(
                        decoration: const BoxDecoration(
                          border: Border(top: BorderSide(color: Color(0xFFF3F4F6))),
                        ),
                        children: [
                          _tblCell(shiftModel.shiftNumber, bold: true),
                          _tblStatus(shiftModel.status),
                          _tblCell('$ordCount', alignRight: true),
                          _tblCell(formatCurrency(shiftModel.totalCashSales), alignRight: true),
                          _tblCell(formatCurrency(nonCash), alignRight: true),
                          _tblCell(formatCurrency(shiftModel.expectedCash), bold: true, alignRight: true),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  SizedBox(
                                    height: 34,
                                    child: OutlinedButton.icon(
                                      onPressed: () => _showShiftBreakdownModal(
                                        shiftModel,
                                        terminalId: terminalId,
                                        terminalName: terminalName,
                                        terminalType: terminalType,
                                      ),
                                      icon: const Icon(Icons.visibility_outlined, size: 15),
                                      label: const Text('View Details'),
                                      style: OutlinedButton.styleFrom(
                                        foregroundColor: AppConstants.posTextDark,
                                        side: const BorderSide(color: Color(0xFFD1D5DB)),
                                        padding: const EdgeInsets.symmetric(horizontal: 10),
                                        textStyle: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                      ),
                                    ),
                                  ),
                                  if (ReceiptService.canPrintHere)
                                    _buildPrintIconButton(
                                      tooltip: 'Print Terminal Z-Report',
                                      isPrinting: _printingZReportKeys.contains(
                                        _zReportPrintKey(shiftModel.id, terminalId: terminalId),
                                      ),
                                      onPressed: () => _handlePrintZReport(
                                        shiftModel,
                                        terminalId: terminalId,
                                        terminalName: terminalName,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    }),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildSelectedTerminalTransactionsSection(String terminalName) {
    final txList = _selectedTerminalTransactions.whereType<Map>().toList();
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Cash Drawer Movements — $terminalName (${txList.length})',
            style: GoogleFonts.inter(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 12),
          if (txList.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: Text(
                _isTerminalSingleDay
                    ? 'No cash drawer movements recorded for $terminalName on this date.'
                    : 'No cash drawer movements recorded for $terminalName in this date range.',
                style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            )
          else
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const minWidth = 680.0;
                    final tableWidth = constraints.maxWidth < minWidth ? minWidth : constraints.maxWidth;
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: tableWidth,
                        child: Table(
                          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                          columnWidths: const {
                            0: FlexColumnWidth(1.2),
                            1: FlexColumnWidth(1.0),
                            2: FlexColumnWidth(1.4),
                            3: FlexColumnWidth(0.9),
                            4: FlexColumnWidth(1.1),
                            5: FlexColumnWidth(1.1),
                          },
                          children: [
                            TableRow(
                              decoration: const BoxDecoration(color: Color(0xFFF9FAFB)),
                              children: [
                                _tblHead('SHIFT #'),
                                _tblHead('TYPE'),
                                _tblHead('REASON'),
                                _tblHead('USER'),
                                _tblHead('AMOUNT', alignRight: true),
                                _tblHead('TIME', alignRight: true),
                              ],
                            ),
                            ...txList.map((tx) {
                              final sNum = tx['shift_number']?.toString() ?? '-';
                              final type = tx['transaction_type']?.toString() ?? '-';
                              final reason = tx['reason']?.toString() ?? '-';
                              final user = tx['username']?.toString() ?? 'Staff';
                              final amt = AppConstants.parseDouble(tx['amount']);
                              final isNegative = type == 'Cash Out' || type == 'Safe Drop';
                              return TableRow(
                                decoration: const BoxDecoration(
                                  border: Border(top: BorderSide(color: Color(0xFFF3F4F6))),
                                ),
                                children: [
                                  _tblCell(sNum),
                                  _tblCell(type, bold: true),
                                  _tblCell(reason),
                                  _tblCell(user),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                                    child: Text(
                                      '${isNegative ? "-" : "+"}${formatCurrency(amt)}',
                                      textAlign: TextAlign.right,
                                      style: GoogleFonts.inter(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w700,
                                        color: isNegative ? const Color(0xFFDC2626) : AppConstants.posGreen,
                                        fontFeatures: const [FontFeature.tabularFigures()],
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    ),
                                  ),
                                  _tblCell(_formatRawDateTime(tx['created_at']), alignRight: true),
                                ],
                              );
                            }),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSelectedTerminalOrdersSection(String terminalName) {
    final ordList = _selectedTerminalOrders.whereType<Map>().toList();
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Transactions & Orders — $terminalName (${ordList.length})',
            style: GoogleFonts.inter(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 12),
          if (ordList.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFF9FAFB),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: Text(
                _isTerminalSingleDay
                    ? 'No transactions recorded on $terminalName for this date.'
                    : 'No transactions recorded on $terminalName in this date range.',
                style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            )
          else
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE5E7EB)),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const minWidth = 720.0;
                    final tableWidth = constraints.maxWidth < minWidth ? minWidth : constraints.maxWidth;
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: tableWidth,
                        child: Table(
                          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                          columnWidths: const {
                            0: FlexColumnWidth(1.1),
                            1: FlexColumnWidth(1.2),
                            2: FlexColumnWidth(0.9),
                            3: FlexColumnWidth(1.0),
                            4: FlexColumnWidth(0.9),
                            5: FlexColumnWidth(1.0),
                            6: FlexColumnWidth(1.1),
                          },
                          children: [
                            TableRow(
                              decoration: const BoxDecoration(color: Color(0xFFF9FAFB)),
                              children: [
                                _tblHead('ORDER #'),
                                _tblHead('SHIFT #'),
                                _tblHead('TYPE'),
                                _tblHead('PAY METHOD'),
                                _tblHead('STATUS'),
                                _tblHead('AMOUNT', alignRight: true),
                                _tblHead('TIME', alignRight: true),
                              ],
                            ),
                            ...ordList.map((ord) {
                              final ordNum = ord['order_number']?.toString() ?? '-';
                              final sNum = ord['shift_number']?.toString() ?? '-';
                              final oType = ord['order_type']?.toString() ?? '-';
                              final pm = ord['payment_method']?.toString() ?? 'Cash';
                              final st = ord['order_status']?.toString() ?? '-';
                              final total = AppConstants.parseDouble(ord['grand_total']);

                              return TableRow(
                                decoration: const BoxDecoration(
                                  border: Border(top: BorderSide(color: Color(0xFFF3F4F6))),
                                ),
                                children: [
                                  _tblCell(ordNum, bold: true),
                                  _tblCell(sNum),
                                  _tblCell(oType),
                                  _tblCell(pm),
                                  _tblCell(st),
                                  _tblCell(formatCurrency(total), bold: true, alignRight: true),
                                  _tblCell(_formatRawDateTime(ord['created_at']), alignRight: true),
                                ],
                              );
                            }),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSelectedTerminalRefundsSection(String terminalName) {
    final refList = _selectedTerminalRefunds.whereType<Map>().toList();
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Refunds — $terminalName (${refList.length})',
            style: GoogleFonts.inter(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFE5E7EB)),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const minWidth = 660.0;
                  final tableWidth = constraints.maxWidth < minWidth ? minWidth : constraints.maxWidth;
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width: tableWidth,
                      child: Table(
                        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                        columnWidths: const {
                          0: FlexColumnWidth(1.3),
                          1: FlexColumnWidth(1.2),
                          2: FlexColumnWidth(1.0),
                          3: FlexColumnWidth(1.4),
                          4: FlexColumnWidth(1.0),
                          5: FlexColumnWidth(1.1),
                        },
                        children: [
                          TableRow(
                            decoration: const BoxDecoration(color: Color(0xFFF9FAFB)),
                            children: [
                              _tblHead('REFUND #'),
                              _tblHead('SHIFT #'),
                              _tblHead('METHOD'),
                              _tblHead('REASON'),
                              _tblHead('AMOUNT', alignRight: true),
                              _tblHead('TIME', alignRight: true),
                            ],
                          ),
                          ...refList.map((r) {
                            return TableRow(
                              decoration: const BoxDecoration(
                                border: Border(top: BorderSide(color: Color(0xFFF3F4F6))),
                              ),
                              children: [
                                _tblCell(r['refund_number']?.toString() ?? '-', bold: true),
                                _tblCell(r['shift_number']?.toString() ?? '-'),
                                _tblCell(r['refund_payment_method']?.toString() ?? 'Cash'),
                                _tblCell(r['refund_reason']?.toString() ?? '-'),
                                _tblCell(
                                  formatCurrency(AppConstants.parseDouble(r['refund_total_amount'])),
                                  bold: true,
                                  alignRight: true,
                                ),
                                _tblCell(_formatRawDateTime(r['created_at']), alignRight: true),
                              ],
                            );
                          }),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatEntry {
  final String label;
  final String value;
  final bool bold;

  const _StatEntry(this.label, this.value, {this.bold = false});
}

// ══════════════════════════════════════════════════════
//  SHARED SALES REVENUE & ROUND-OFF PARSER
// ══════════════════════════════════════════════════════

class _SalesRevenueTotals {
  final double grossSales;
  final double discount;
  final double gst;
  final double productBasedTax;
  final List<Map<String, dynamic>> discountItems;
  final List<Map<String, dynamic>> promoItems;
  final List<Map<String, dynamic>> voucherItems;
  final double totalCouponDiscount;
  final double totalCouponPromoCode;
  final double totalCouponVoucher;
  final double totalCoupons;
  final double totalCredits;
  final double totalPoints;
  final double netSales;
  final double roundUp;
  final double roundDown;
  final double roundOff;
  final double totalCollection;

  const _SalesRevenueTotals({
    required this.grossSales,
    required this.discount,
    required this.gst,
    this.productBasedTax = 0.0,
    required this.discountItems,
    required this.promoItems,
    required this.voucherItems,
    required this.totalCouponDiscount,
    required this.totalCouponPromoCode,
    required this.totalCouponVoucher,
    required this.totalCoupons,
    required this.totalCredits,
    this.totalPoints = 0.0,
    required this.netSales,
    required this.roundUp,
    required this.roundDown,
    required this.roundOff,
    required this.totalCollection,
  });

  factory _SalesRevenueTotals.fromMap(
    Map<String, dynamic> rev, {
    Map<String, dynamic>? fallbackSummary,
  }) {
    final sum = fallbackSummary ?? const <String, dynamic>{};
    final revGrossSales = rev.containsKey('gross_sales')
        ? AppConstants.parseDouble(rev['gross_sales'])
        : AppConstants.parseDouble(sum['gross_sales']);
    final revDiscount = rev.containsKey('discount')
        ? AppConstants.parseDouble(rev['discount'])
        : AppConstants.parseDouble(sum['discount']);
    final revGst = rev.containsKey('gst')
        ? AppConstants.parseDouble(rev['gst'])
        : AppConstants.parseDouble(sum['gst']);
    final revProductBasedTax = rev.containsKey('product_based_tax')
        ? AppConstants.parseDouble(rev['product_based_tax'])
        : (sum.containsKey('product_based_tax')
            ? AppConstants.parseDouble(sum['product_based_tax'])
            : OrderTaxBreakdownItem.parseList(
                (rev['tax_breakdown'] is List &&
                        (rev['tax_breakdown'] as List).isNotEmpty)
                    ? rev['tax_breakdown']
                    : sum['tax_breakdown'],
              )
                .where((t) => t.taxSource == 'product_wise')
                .fold<double>(0.0, (s, t) => s + t.taxAmount));

    final rawCb = rev['coupon_breakdown'] ?? sum['coupon_breakdown'];
    final cb = rawCb is Map
        ? Map<String, dynamic>.from(rawCb)
        : <String, dynamic>{};

    List<Map<String, dynamic>> parseItems(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }

    final discountItems = parseItems(cb['discount_items']);
    final promoItems = parseItems(cb['promo_code_items']);
    final voucherItems = parseItems(cb['voucher_items']);

    final totalCouponDiscount = cb.containsKey('total_coupon_discount')
        ? AppConstants.parseDouble(cb['total_coupon_discount'])
        : discountItems.fold<double>(
            0.0, (acc, e) => acc + AppConstants.parseDouble(e['amount']));
    final totalCouponPromoCode = cb.containsKey('total_coupon_promo_code')
        ? AppConstants.parseDouble(cb['total_coupon_promo_code'])
        : promoItems.fold<double>(
            0.0, (acc, e) => acc + AppConstants.parseDouble(e['amount']));
    final totalCouponVoucher = cb.containsKey('total_coupon_voucher')
        ? AppConstants.parseDouble(cb['total_coupon_voucher'])
        : voucherItems.fold<double>(
            0.0, (acc, e) => acc + AppConstants.parseDouble(e['amount']));

    final totalCoupons = rev.containsKey('coupons')
        ? AppConstants.parseDouble(rev['coupons'])
        : (cb.containsKey('total_coupons')
            ? AppConstants.parseDouble(cb['total_coupons'])
            : (totalCouponDiscount + totalCouponPromoCode + totalCouponVoucher));

    final totalCredits = rev.containsKey('credits')
        ? AppConstants.parseDouble(rev['credits'])
        : (rev.containsKey('total_credits_sales')
            ? AppConstants.parseDouble(rev['total_credits_sales'])
            : (rev.containsKey('credits_sales')
                ? AppConstants.parseDouble(rev['credits_sales'])
                : AppConstants.parseDouble(
                    sum['credits'] ?? sum['total_credits_sales'] ?? sum['credits_sales'])));

    final totalPoints = rev.containsKey('points')
        ? AppConstants.parseDouble(rev['points'])
        : (rev.containsKey('total_points_sales')
            ? AppConstants.parseDouble(rev['total_points_sales'])
            : (rev.containsKey('points_sales')
                ? AppConstants.parseDouble(rev['points_sales'])
                : AppConstants.parseDouble(
                    sum['points'] ?? sum['total_points_sales'] ?? sum['points_sales'])));

    final hasFullComponents = rev.containsKey('gross_sales') &&
        (rev.containsKey('discount') ||
            rev.containsKey('coupons') ||
            rev.containsKey('gst') ||
            rawCb != null ||
            !rev.containsKey('net_sales'));

    final revNetSales = hasFullComponents
        ? (revGrossSales - revDiscount - totalCoupons)
        : (rev.containsKey('net_sales')
            ? AppConstants.parseDouble(rev['net_sales'])
            : (revGrossSales - revDiscount - totalCoupons));

    final roundUp = rev.containsKey('round_up')
        ? AppConstants.parseDouble(rev['round_up'])
        : AppConstants.parseDouble(sum['round_up']);
    final roundDown = rev.containsKey('round_down')
        ? AppConstants.parseDouble(rev['round_down'])
        : AppConstants.parseDouble(sum['round_down']);
    final roundOff = rev.containsKey('round_off')
        ? AppConstants.parseDouble(rev['round_off'])
        : (sum.containsKey('round_off')
            ? AppConstants.parseDouble(sum['round_off'])
            : (roundUp + roundDown));

    final hasTaxBreakdown = hasFullComponents || rev.containsKey('gst') || rev.containsKey('round_off');
    final revTotalCollection = hasTaxBreakdown
        ? (revNetSales + revGst + roundOff)
        : (rev.containsKey('total_collection')
            ? AppConstants.parseDouble(rev['total_collection'])
            : (sum.containsKey('total_collection')
                ? AppConstants.parseDouble(sum['total_collection'])
                : (revNetSales + revGst + roundOff)));

    return _SalesRevenueTotals(
      grossSales: revGrossSales,
      discount: revDiscount,
      gst: revGst,
      productBasedTax: revProductBasedTax,
      discountItems: discountItems,
      promoItems: promoItems,
      voucherItems: voucherItems,
      totalCouponDiscount: totalCouponDiscount,
      totalCouponPromoCode: totalCouponPromoCode,
      totalCouponVoucher: totalCouponVoucher,
      totalCoupons: totalCoupons,
      totalCredits: totalCredits,
      totalPoints: totalPoints,
      netSales: revNetSales,
      roundUp: roundUp,
      roundDown: roundDown,
      roundOff: roundOff,
      totalCollection: revTotalCollection,
    );
  }
}

// ══════════════════════════════════════════════════════
//  REUSABLE REVENUE & ROUND-OFF BREAKDOWN SECTION
// ══════════════════════════════════════════════════════

class _RevenueAndRoundOffBreakdownSection extends StatelessWidget {
  final Map<String, dynamic> rev;
  final String? title;

  const _RevenueAndRoundOffBreakdownSection({
    required this.rev,
    this.title,
  });

  List<Widget> _buildTaxBreakdownSubRows(
    Map<String, dynamic> rev,
    Widget Function(String, double, {bool bold, bool highlight, double leftIndent, String? customValueText, Color? customColor}) buildRow,
  ) {
    final nestedZ = rev['z_report_revenue'];
    final revTb = rev['tax_breakdown'];
    final rawTb = (revTb is List && revTb.isNotEmpty)
        ? revTb
        : (nestedZ is Map ? nestedZ['tax_breakdown'] : null);
    final parsed = OrderTaxBreakdownItem.parseList(rawTb);
    if (!hasDetailedTaxBreakdown(parsed)) return const [];
    return [
      for (final t in parsed)
        buildRow('  ${t.displayLabel}', t.taxAmount, leftIndent: 8),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final totals = _SalesRevenueTotals.fromMap(rev);
    final revGrossSales = totals.grossSales;
    final revDiscount = totals.discount;
    final revGst = totals.gst;
    final revProductBasedTax = totals.productBasedTax;
    final discountItems = totals.discountItems;
    final promoItems = totals.promoItems;
    final voucherItems = totals.voucherItems;
    final totalCouponDiscount = totals.totalCouponDiscount;
    final totalCouponPromoCode = totals.totalCouponPromoCode;
    final totalCouponVoucher = totals.totalCouponVoucher;
    final totalCoupons = totals.totalCoupons;
    final totalCredits = totals.totalCredits;
    final totalPoints = totals.totalPoints;
    final revNetSales = totals.netSales;
    final roundUp = totals.roundUp;
    final roundDown = totals.roundDown;
    final roundOff = totals.roundOff;
    final revTotalCollection = totals.totalCollection;

    Widget buildKeyValueRow(
      String label,
      double amount, {
      bool bold = false,
      bool highlight = false,
      double leftIndent = 0,
      String? customValueText,
      Color? customColor,
    }) {
      return Container(
        padding: EdgeInsets.fromLTRB(12 + leftIndent, 8, 12, 8),
        decoration: BoxDecoration(
          color: highlight ? AppConstants.posGreenLight : null,
          border: const Border(top: BorderSide(color: Color(0xFFF3F4F6))),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
                  color: highlight
                      ? AppConstants.posGreenDark
                      : AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
            const SizedBox(width: 12),
            Text(
              customValueText ?? formatCurrency(amount),
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                color: customColor ??
                    (highlight
                        ? AppConstants.posGreenDark
                        : AppConstants.posTextDark),
                fontFeatures: const [FontFeature.tabularFigures()],
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      );
    }

    Widget buildCouponCategoryBlock({
      required String heading,
      required String emptyLabel,
      required String totalLabel,
      required List<Map<String, dynamic>> items,
      required double subtotal,
    }) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: const BoxDecoration(
              color: Color(0xFFF9FAFB),
              border: Border(top: BorderSide(color: Color(0xFFE5E7EB))),
            ),
            child: Text(
              heading,
              style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: AppConstants.posTextMedium,
                letterSpacing: 0.3,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          if (items.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(24, 7, 12, 7),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0xFFF3F4F6))),
              ),
              child: Text(
                emptyLabel,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: AppConstants.posTextLight,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            )
          else
            for (final item in items)
              buildKeyValueRow(
                item['title']?.toString() ?? 'Coupon',
                AppConstants.parseDouble(item['amount']),
                leftIndent: 12,
              ),
          buildKeyValueRow(totalLabel, subtotal, bold: true, leftIndent: 12),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title != null) ...[
          Text(
            title!,
            style: GoogleFonts.inter(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 14),
        ],
        Text(
          'Discount & Coupons Breakdown',
          style: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFE5E7EB)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  color: const Color(0xFFF9FAFB),
                  child: Text(
                    'A. DISCOUNT',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                buildKeyValueRow('DISCOUNT', revDiscount, bold: true),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF9FAFB),
                    border: Border(top: BorderSide(color: Color(0xFFE5E7EB))),
                  ),
                  child: Text(
                    'B. COUPONS',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                buildCouponCategoryBlock(
                  heading: '1. COUPON DISCOUNT',
                  emptyLabel: 'No Coupon Discounts applied',
                  totalLabel: 'Total Coupon Discount',
                  items: discountItems,
                  subtotal: totalCouponDiscount,
                ),
                buildCouponCategoryBlock(
                  heading: '2. COUPON PROMO CODE',
                  emptyLabel: 'No Promo Codes applied',
                  totalLabel: 'Total Coupon Promo Code',
                  items: promoItems,
                  subtotal: totalCouponPromoCode,
                ),
                buildCouponCategoryBlock(
                  heading: '3. COUPON VOUCHER',
                  emptyLabel: 'No Vouchers applied',
                  totalLabel: 'Total Coupon Voucher',
                  items: voucherItems,
                  subtotal: totalCouponVoucher,
                ),
                buildKeyValueRow('TOTAL COUPONS', totalCoupons, bold: true, highlight: true),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF9FAFB),
                    border: Border(top: BorderSide(color: Color(0xFFE5E7EB))),
                  ),
                  child: Text(
                    'C. CREDITS',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                buildKeyValueRow('TOTAL CREDITS', totalCredits, bold: true, highlight: true),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: const BoxDecoration(
                    color: Color(0xFFF9FAFB),
                    border: Border(top: BorderSide(color: Color(0xFFE5E7EB))),
                  ),
                  child: Text(
                    'D. POINTS',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                buildKeyValueRow('TOTAL POINTS', totalPoints, bold: true, highlight: true),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        // ── ROUND OFF SECTION (Directly above Total Shift Revenue) ──
        Text(
          'ROUND OFF',
          style: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFE5E7EB)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                buildKeyValueRow(
                  'Round Off',
                  roundOff,
                  bold: true,
                  customValueText: roundOff == 0
                      ? formatCurrency(0)
                      : (roundOff > 0
                          ? '+${formatCurrency(roundOff)}'
                          : '-${formatCurrency(roundOff.abs())}'),
                  customColor: roundOff > 0
                      ? AppConstants.posGreenDark
                      : (roundOff < 0 ? const Color(0xFFDC2626) : null),
                ),
                buildKeyValueRow(
                  'Round Up',
                  roundUp,
                  customValueText: roundUp == 0 ? formatCurrency(0) : '+${formatCurrency(roundUp)}',
                  customColor: roundUp > 0 ? AppConstants.posGreenDark : null,
                ),
                buildKeyValueRow(
                  'Round Down',
                  roundDown,
                  customValueText: roundDown == 0 ? formatCurrency(0) : '-${formatCurrency(roundDown.abs())}',
                  customColor: roundDown != 0 ? const Color(0xFFDC2626) : null,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        // ── SALES SUMMARY SECTION ──
        Text(
          'SALES SUMMARY',
          style: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFE5E7EB)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                buildKeyValueRow('GROSS SALES', revGrossSales, bold: true),
                buildKeyValueRow('DISCOUNT', revDiscount),
                buildKeyValueRow('COUPONS', totalCoupons),
                buildKeyValueRow('CREDITS', totalCredits),
                buildKeyValueRow('GST', revGst),
                // Multi-tax sub-rows
                ..._buildTaxBreakdownSubRows(rev, buildKeyValueRow),
                buildKeyValueRow('Product Based Tax', revProductBasedTax),
                buildKeyValueRow('NET SALES', revNetSales, bold: true, highlight: true),
                buildKeyValueRow('TOTAL COLLECTION', revTotalCollection, bold: true, highlight: true),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ══════════════════════════════════════════════════════
//  SHIFT BREAKDOWN & TRANSACTIONS MODAL
// ══════════════════════════════════════════════════════

class _ShiftBreakdownDialog extends StatefulWidget {
  final int shiftId;
  final CashShiftModel initialShift;
  final int? terminalId;
  final String? terminalName;
  final String? terminalType;

  const _ShiftBreakdownDialog({
    required this.shiftId,
    required this.initialShift,
    this.terminalId,
    this.terminalName,
    this.terminalType,
  });

  @override
  State<_ShiftBreakdownDialog> createState() => _ShiftBreakdownDialogState();
}

class _ShiftBreakdownDialogState extends State<_ShiftBreakdownDialog> {
  bool _isLoading = true;
  bool _isPrinting = false;
  Map<String, dynamic>? _details;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final res = await CashFloatService.instance.fetchShiftDetails(
      widget.shiftId,
      terminalId: widget.terminalId,
    );
    if (mounted) {
      setState(() {
        _isLoading = false;
        _details = res;
      });
    }
  }

  Future<void> _printZReport(CashShiftModel s) async {
    if (_isPrinting) return;
    setState(() => _isPrinting = true);
    try {
      Map<String, dynamic>? summary = await CashFloatService.instance.fetchShiftSummary(
        widget.shiftId,
        terminalId: widget.terminalId,
      );

      if (summary == null && _details?['summary'] is Map) {
        summary = Map<String, dynamic>.from(_details!['summary'] as Map);
      }

      if (summary == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Could not load shift Z-Report summary for printing.'),
              backgroundColor: AppConstants.posRed,
            ),
          );
        }
        return;
      }

      final success = await ReceiptService.printShiftZReport(
        summary: summary,
        includeDetailedRevenue: true,
      );
      if (mounted) {
        final targetName = widget.terminalName ?? s.terminalName;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(success
                ? 'Z-Report sent to printer for Shift #${s.shiftNumber} ($targetName)'
                : 'Could not print Z-Report. Please verify printer connectivity.'),
            backgroundColor: success ? AppConstants.posGreen : AppConstants.posRed,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  String _formatModalDateTime(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  DateTime? _parseModalTimestamp(dynamic raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    if (s.isEmpty) return null;
    final parsed = DateTime.tryParse(s);
    if (parsed == null) return null;
    final hasZone = s.endsWith('Z') || RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(s);
    return hasZone ? parsed.toLocal() : parsed;
  }

  String _formatModalTime(dynamic raw) {
    final parsed = _parseModalTimestamp(raw);
    if (parsed != null) {
      final hh = parsed.hour.toString().padLeft(2, '0');
      final mm = parsed.minute.toString().padLeft(2, '0');
      return '$hh:$mm';
    }
    if (raw == null) return '-';
    final str = raw.toString();
    return str.length >= 16 ? str.substring(11, 16) : '-';
  }

  Widget _modalTimeAndDateCell(dynamic raw) {
    final dt = _parseModalTimestamp(raw);
    String timeStr = '-';
    String? dateStr;
    if (dt != null) {
      final hh = dt.hour.toString().padLeft(2, '0');
      final mm = dt.minute.toString().padLeft(2, '0');
      final y = dt.year.toString().padLeft(4, '0');
      final m = dt.month.toString().padLeft(2, '0');
      final d = dt.day.toString().padLeft(2, '0');
      timeStr = '$hh:$mm';
      dateStr = '$y-$m-$d';
    } else if (raw != null) {
      final s = raw.toString().trim();
      if (s.length >= 16) {
        dateStr = s.substring(0, 10);
        timeStr = s.substring(11, 16);
      }
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      child: Align(
        alignment: Alignment.centerRight,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                timeStr,
                maxLines: 1,
                softWrap: false,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextDark,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              if (dateStr != null) ...[
                const SizedBox(width: 8),
                Text(
                  dateStr,
                  maxLines: 1,
                  softWrap: false,
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: AppConstants.posTextMedium,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rawShift = _details?['shift'];
    final s = (rawShift is Map && rawShift['shift_number'] != null)
        ? CashShiftModel.fromJson(Map<String, dynamic>.from(rawShift))
        : widget.initialShift;
    final rawSummary = _details?['summary'];
    final sum = rawSummary is Map ? Map<String, dynamic>.from(rawSummary) : <String, dynamic>{};

    final selTermMap = _details?['selected_terminal'] is Map
        ? Map<String, dynamic>.from(_details!['selected_terminal'] as Map)
        : null;
    final isTerminalScoped = widget.terminalId != null;
    final termName = selTermMap?['terminal_name']?.toString() ??
        widget.terminalName ??
        s.terminalName;
    final termType = selTermMap?['terminal_type']?.toString() ??
        widget.terminalType ??
        s.terminalType;

    final rawZRev = sum['z_report_revenue'] is Map
        ? Map<String, dynamic>.from(sum['z_report_revenue'] as Map)
        : null;

    final salesTotals = rawZRev != null
        ? _SalesRevenueTotals.fromMap(rawZRev, fallbackSummary: sum)
        : null;

    final grossSales = salesTotals != null
        ? salesTotals.grossSales
        : (sum.containsKey('gross_sales')
            ? AppConstants.parseDouble(sum['gross_sales'])
            : (s.totalCashSales + s.totalCardSales + s.totalUpiSales + s.totalCreditsSales + s.totalOtherSales));
    final totalRefunds = sum.containsKey('total_refunds')
        ? AppConstants.parseDouble(sum['total_refunds'])
        : s.totalCashRefunds;
    final netSales = salesTotals != null
        ? salesTotals.netSales
        : (sum.containsKey('net_sales')
            ? AppConstants.parseDouble(sum['net_sales'])
            : (grossSales - totalRefunds));
    final totalCollection = salesTotals != null
        ? salesTotals.totalCollection
        : (sum.containsKey('total_collection')
            ? AppConstants.parseDouble(sum['total_collection'])
            : s.zReportTotalCollection);
    final nonCashSales = s.totalCardSales + s.totalUpiSales + s.totalCreditsSales + s.totalPointsSales + s.totalOtherSales;
    final creditsUsed = salesTotals != null
        ? salesTotals.totalCredits
        : (sum.containsKey('credits')
            ? AppConstants.parseDouble(sum['credits'])
            : (sum.containsKey('total_credits_sales')
                ? AppConstants.parseDouble(sum['total_credits_sales'])
                : s.totalCreditsSales));
    final pointsUsed = salesTotals != null
        ? salesTotals.totalPoints
        : (sum.containsKey('points')
            ? AppConstants.parseDouble(sum['points'])
            : (sum.containsKey('total_points_sales')
                ? AppConstants.parseDouble(sum['total_points_sales'])
                : s.totalPointsSales));

    final rawBreakdown = sum['payment_breakdown'] ??
        (rawShift is Map ? rawShift['payment_breakdown'] : null);
    final paymentBreakdown = rawBreakdown is List
        ? rawBreakdown.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];

    final rawRefundBreakdown = sum['refund_breakdown'] ??
        (rawShift is Map ? rawShift['refund_breakdown'] : null);
    final refundBreakdown = rawRefundBreakdown is List
        ? rawRefundBreakdown.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : s.refundBreakdown.map((e) => e.toJson()).toList();
    final modalTotalRefundedOrders = AppConstants.parseInt(
      sum['total_refunded_orders'] ?? (rawShift is Map ? rawShift['total_refunded_orders'] : null) ?? s.totalRefundedOrders,
    );

    final refundsList = (_details?['refunds'] as List?)?.whereType<Map>().toList() ?? <Map>[];

    final summaryTiles = <_StatEntry>[
      _StatEntry('Opening Float', formatCurrency(s.openingFloat)),
      _StatEntry('Cash In', formatCurrency(s.totalCashIn)),
      _StatEntry('Cash Out', formatCurrency(s.totalCashOut)),
      _StatEntry('Cash Sales', formatCurrency(s.totalCashSales)),
      _StatEntry('Refunds', formatCurrency(s.totalCashRefunds)),
      _StatEntry('Expected in Till', formatCurrency(s.expectedCash), bold: true),
      _StatEntry('Non-Cash Sales', formatCurrency(nonCashSales)),
      _StatEntry('Credits Used', formatCurrency(creditsUsed)),
      _StatEntry('Points Used', formatCurrency(pointsUsed)),
      _StatEntry('Gross Sales', formatCurrency(grossSales), bold: true),
      _StatEntry('Total Refunds', formatCurrency(totalRefunds)),
      _StatEntry('Net Sales', formatCurrency(netSales), bold: true),
      _StatEntry('Total Collection', formatCurrency(totalCollection), bold: true),
      _StatEntry('Status', s.status),
      _StatEntry(
        'Variance',
        s.discrepancy != null
            ? (s.isBalanced
                ? 'Balanced'
                : (s.isOver
                    ? '+${formatCurrency(s.discrepancy!)}'
                    : '-${formatCurrency(s.discrepancy!.abs())}'))
            : (isTerminalScoped && termType != TerminalModel.typePrimary
                ? 'Shared Drawer'
                : 'Active'),
      ),
    ];

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 800, maxHeight: 820),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.receipt_long_rounded, color: AppConstants.posGreenDark, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isTerminalScoped
                              ? 'Terminal Z-Report — $termName ($termType)'
                              : 'Shift #${s.shiftNumber} — Detailed Breakdown',
                          style: GoogleFonts.inter(fontSize: 17, fontWeight: FontWeight.w800, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isTerminalScoped
                              ? 'Shift #${s.shiftNumber} • Strictly filtered to $termName • Opened: ${_formatModalDateTime(s.openedAt)}'
                              : '$termName • Opened: ${_formatModalDateTime(s.openedAt)}',
                          style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'Close',
                    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              const Divider(height: 1, color: Color(0xFFE5E7EB)),
              const SizedBox(height: 16),

              Expanded(
                child: _isLoading
                    ? const Center(child: CircularProgressIndicator(color: AppConstants.posGreen))
                    : SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Cash Drawer Reconciliation Summary Cards
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF9FAFB),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: const Color(0xFFE5E7EB)),
                              ),
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final cols = constraints.maxWidth >= 600 ? 6 : 3;
                                  final rows = <List<_StatEntry>>[];
                                  for (int i = 0; i < summaryTiles.length; i += cols) {
                                    rows.add(summaryTiles.sublist(
                                      i,
                                      i + cols > summaryTiles.length
                                          ? summaryTiles.length
                                          : i + cols,
                                    ));
                                  }
                                  return Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      for (int r = 0; r < rows.length; r++) ...[
                                        if (r > 0) ...[
                                          const SizedBox(height: 12),
                                          const Divider(height: 1, color: Color(0xFFE5E7EB)),
                                          const SizedBox(height: 12),
                                        ],
                                        Row(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            for (final item in rows[r])
                                              _sumTile(item.label, item.value, bold: item.bold),
                                            for (int pad = rows[r].length; pad < cols; pad++)
                                              const Expanded(child: SizedBox()),
                                          ],
                                        ),
                                      ],
                                    ],
                                  );
                                },
                              ),
                            ),
                            const SizedBox(height: 18),

                            // Z-Report Payment Details Breakdown
                            Text(
                              isTerminalScoped
                                  ? 'Payment Details — $termName'
                                  : 'Payment Details Breakdown',
                              style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 10),
                            _buildPaymentBreakdownSection(paymentBreakdown, s),
                            const SizedBox(height: 16),
                            _buildTotalRefundsSection(refundBreakdown, modalTotalRefundedOrders, totalRefunds),
                            if (rawZRev != null || sum.isNotEmpty) ...[
                              const SizedBox(height: 20),
                              _buildDiscountCouponRevenueSection(rawZRev ?? sum),
                            ],
                            const SizedBox(height: 20),

                            // Cash Movement Transactions
                            Text(
                              isTerminalScoped
                                  ? 'Cash Movements — $termName (${(_details?['transactions'] as List?)?.length ?? 0})'
                                  : 'Cash Movements & Float Adjustments',
                              style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 10),
                            _buildTransactionsTable(),
                            const SizedBox(height: 20),

                            // Linked Orders
                            Text(
                              isTerminalScoped
                                  ? 'Transactions & Orders — $termName (${(_details?['orders'] as List?)?.length ?? 0})'
                                  : 'Associated Orders (${(_details?['orders'] as List?)?.length ?? 0})',
                              style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            const SizedBox(height: 10),
                            _buildOrdersTable(),

                            if (refundsList.isNotEmpty) ...[
                              const SizedBox(height: 20),
                              Text(
                                'Refunds (${refundsList.length})',
                                style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              const SizedBox(height: 10),
                              _buildRefundsTable(refundsList),
                            ],
                          ],
                        ),
                      ),
              ),

              const SizedBox(height: 16),
              const Divider(height: 1, color: Color(0xFFE5E7EB)),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (ReceiptService.canPrintHere) ...[
                    SizedBox(
                      height: 42,
                      child: OutlinedButton.icon(
                        onPressed: _isLoading || _isPrinting ? null : () => _printZReport(s),
                        icon: _isPrinting
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: AppConstants.posGreenDark,
                                ),
                              )
                            : const Icon(Icons.print_rounded, size: 16),
                        label: Text(
                          _isPrinting ? 'Printing...' : 'Print Z-Report',
                          style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: AppConstants.posGreenDark,
                          disabledBackgroundColor: Colors.white,
                          disabledForegroundColor:
                              _isPrinting ? AppConstants.posGreenDark : const Color(0xFF9CA3AF),
                          side: BorderSide(
                            color: (_isLoading && !_isPrinting)
                                ? const Color(0xFFD1D5DB)
                                : AppConstants.posGreen,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  SizedBox(
                    height: 42,
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(context),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppConstants.posGreen,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                      ),
                      child: Text(
                        'Close',
                        style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDiscountCouponRevenueSection(Map<String, dynamic> rev) {
    return _RevenueAndRoundOffBreakdownSection(rev: rev);
  }

  Widget _buildPaymentBreakdownSection(
    List<Map<String, dynamic>> breakdown,
    CashShiftModel s,
  ) {
    if (breakdown.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFF9FAFB),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE5E7EB)),
        ),
        child: Text(
          widget.terminalId != null
              ? 'No completed payments recorded for this terminal in this shift.'
              : 'Cash: ${formatCurrency(s.totalCashSales)}  •  Card: ${formatCurrency(s.totalCardSales)}  •  UPI: ${formatCurrency(s.totalUpiSales)}  •  Credits: ${formatCurrency(s.totalCreditsSales)}  •  Points: ${formatCurrency(s.totalPointsSales)}  •  Other: ${formatCurrency(s.totalOtherSales)}',
          style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: Table(
          defaultVerticalAlignment: TableCellVerticalAlignment.middle,
          columnWidths: const {
            0: FlexColumnWidth(2.0),
            1: FlexColumnWidth(1.0),
            2: FlexColumnWidth(1.2),
          },
          children: [
            TableRow(
              decoration: const BoxDecoration(color: Color(0xFFF9FAFB)),
              children: [
                _modalHead('PAYMENT METHOD'),
                _modalHead('ORDERS', alignRight: true),
                _modalHead('AMOUNT', alignRight: true),
              ],
            ),
            ...breakdown.map((pm) {
              final method = pm['payment_method']?.toString() ?? 'Cash';
              final cnt = AppConstants.parseInt(pm['order_count']);
              final amt = AppConstants.parseDouble(pm['total_amount']);
              return TableRow(
                decoration: const BoxDecoration(
                  border: Border(top: BorderSide(color: Color(0xFFF3F4F6))),
                ),
                children: [
                  _modalCell(method, bold: true),
                  _modalCell('$cnt', alignRight: true),
                  _modalCell(formatCurrency(amt), bold: true, alignRight: true),
                ],
              );
            }),
          ],
        ),
      ),
    );
  }

  Widget _buildTotalRefundsSection(
    List<Map<String, dynamic>> breakdown,
    int totalRefundedOrders,
    double totalRefundAmt,
  ) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              color: const Color(0xFFF9FAFB),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'TOTAL REFUNDS',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Total Refunded Orders: $totalRefundedOrders',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFFDC2626),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFFE5E7EB)),
            if (breakdown.isEmpty && totalRefundAmt <= 0)
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  'No refunds recorded for this shift.',
                  style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              )
            else
              Table(
                defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                columnWidths: const {
                  0: FlexColumnWidth(2.0),
                  1: FlexColumnWidth(1.0),
                  2: FlexColumnWidth(1.2),
                },
                children: [
                  TableRow(
                    decoration: const BoxDecoration(color: Color(0xFFFAFAFA)),
                    children: [
                      _modalHead('PAYMENT TYPE'),
                      _modalHead('REFUNDED ORDERS', alignRight: true),
                      _modalHead('REFUND AMOUNT', alignRight: true),
                    ],
                  ),
                  ...breakdown.map((item) {
                    final method = item['payment_method']?.toString() ?? 'Cash';
                    final cnt = AppConstants.parseInt(
                      item['refunded_order_count'] ?? item['order_count'] ?? item['refund_count'],
                    );
                    final amt = AppConstants.parseDouble(
                      item['total_amount'] ?? item['refund_amount'],
                    );
                    return TableRow(
                      decoration: const BoxDecoration(
                        border: Border(top: BorderSide(color: Color(0xFFF3F4F6))),
                      ),
                      children: [
                        _modalCell(method, bold: true),
                        _modalCell('$cnt', alignRight: true),
                        _modalCell(formatCurrency(amt), bold: true, alignRight: true),
                      ],
                    );
                  }),
                  TableRow(
                    decoration: const BoxDecoration(
                      color: Color(0xFFFEF2F2),
                      border: Border(top: BorderSide(color: Color(0xFFFECACA), width: 1.5)),
                    ),
                    children: [
                      _modalCell('Total Refunded', bold: true),
                      _modalCell('$totalRefundedOrders', bold: true, alignRight: true),
                      _modalCell(formatCurrency(totalRefundAmt), bold: true, alignRight: true),
                    ],
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildRefundsTable(List<Map> list) {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const minWidth = 520.0;
            final tableWidth = constraints.maxWidth < minWidth ? minWidth : constraints.maxWidth;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: tableWidth,
                child: Table(
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  columnWidths: const {
                    0: FlexColumnWidth(1.3),
                    1: FlexColumnWidth(1.0),
                    2: FlexColumnWidth(1.4),
                    3: FlexColumnWidth(1.0),
                    4: FlexColumnWidth(1.0),
                  },
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(color: Color(0xFFF9FAFB)),
                      children: [
                        _modalHead('REFUND #'),
                        _modalHead('METHOD'),
                        _modalHead('REASON'),
                        _modalHead('AMOUNT', alignRight: true),
                        _modalHead('TIME', alignRight: true),
                      ],
                    ),
                    ...list.map((ref) {
                      return TableRow(
                        decoration: const BoxDecoration(
                          border: Border(top: BorderSide(color: Color(0xFFF3F4F6))),
                        ),
                        children: [
                          _modalCell(ref['refund_number']?.toString() ?? '-', bold: true),
                          _modalCell(ref['refund_payment_method']?.toString() ?? 'Cash'),
                          _modalCell(ref['refund_reason']?.toString() ?? '-'),
                          _modalCell(
                            formatCurrency(AppConstants.parseDouble(ref['refund_total_amount'])),
                            color: const Color(0xFFDC2626),
                            bold: true,
                            alignRight: true,
                          ),
                          _modalCell(_formatModalTime(ref['created_at']), alignRight: true),
                        ],
                      );
                    }),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _sumTile(String label, String value, {bool bold = false}) {
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(fontSize: 10.5, color: AppConstants.posTextLight, fontWeight: FontWeight.w500).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 3),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                color: AppConstants.posTextDark,
                fontFeatures: const [FontFeature.tabularFigures()],
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTransactionsTable() {
    final list = (_details?['transactions'] as List?) ?? [];
    if (list.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFF9FAFB),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE5E7EB)),
        ),
        child: Center(
          child: Text(
            widget.terminalId != null
                ? 'No cash drawer movements for this terminal in this shift.'
                : 'No manual cash transactions (Cash In / Cash Out) in this shift.',
            style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const minWidth = 640.0;
            final tableWidth = constraints.maxWidth < minWidth ? minWidth : constraints.maxWidth;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: tableWidth,
                child: Table(
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  columnWidths: const {
                    0: FlexColumnWidth(1.15),
                    1: FlexColumnWidth(0.95),
                    2: FlexColumnWidth(1.35),
                    3: FlexColumnWidth(0.90),
                    4: FlexColumnWidth(1.55),
                  },
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(color: Color(0xFFF9FAFB)),
                      children: [
                        _modalHead('TYPE'),
                        _modalHead('AMOUNT', alignRight: true),
                        _modalHead('REASON'),
                        _modalHead('USER'),
                        _modalHead('TIME & DATE', alignRight: true),
                      ],
                    ),
                    ...list.whereType<Map>().map((tx) {
                      final type = tx['transaction_type']?.toString() ?? '-';
                      final amt = AppConstants.parseDouble(tx['amount']);
                      final reason = tx['reason']?.toString() ?? '-';
                      final user = tx['username']?.toString() ?? 'Staff';

                      final isNegative = type == 'Cash Out' || type == 'Safe Drop';

                      return TableRow(
                        decoration: const BoxDecoration(
                          border: Border(top: BorderSide(color: Color(0xFFF3F4F6))),
                        ),
                        children: [
                          _modalCell(type, bold: true),
                          _modalCell(
                            '${isNegative ? "-" : "+"}${formatCurrency(amt)}',
                            color: isNegative ? const Color(0xFFDC2626) : AppConstants.posGreen,
                            bold: true,
                            alignRight: true,
                          ),
                          _modalCell(reason),
                          _modalCell(user),
                          _modalTimeAndDateCell(tx['created_at']),
                        ],
                      );
                    }),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildOrdersTable() {
    final list = (_details?['orders'] as List?) ?? [];
    if (list.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFF9FAFB),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE5E7EB)),
        ),
        child: Center(
          child: Text(
            widget.terminalId != null
                ? 'No transactions or orders recorded for this terminal in this shift.'
                : 'No orders linked to this shift yet.',
            style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const minWidth = 520.0;
            final tableWidth = constraints.maxWidth < minWidth ? minWidth : constraints.maxWidth;
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: tableWidth,
                child: Table(
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  columnWidths: const {
                    0: FlexColumnWidth(1.3),
                    1: FlexColumnWidth(1.0),
                    2: FlexColumnWidth(1.0),
                    3: FlexColumnWidth(1.0),
                    4: FlexColumnWidth(1.0),
                  },
                  children: [
                    TableRow(
                      decoration: const BoxDecoration(color: Color(0xFFF9FAFB)),
                      children: [
                        _modalHead('ORDER #'),
                        _modalHead('PAY METHOD'),
                        _modalHead('STATUS'),
                        _modalHead('TOTAL', alignRight: true),
                        _modalHead('TIME', alignRight: true),
                      ],
                    ),
                    ...list.whereType<Map>().take(100).map((ord) {
                      final ordNum = ord['order_number']?.toString() ?? '-';
                      final method = ord['payment_method']?.toString() ?? 'Cash';
                      final status = ord['order_status']?.toString() ?? '-';
                      final total = AppConstants.parseDouble(ord['grand_total']);
                      final time = _formatModalTime(ord['created_at']);

                      return TableRow(
                        decoration: const BoxDecoration(
                          border: Border(top: BorderSide(color: Color(0xFFF3F4F6))),
                        ),
                        children: [
                          _modalCell(ordNum, bold: true),
                          _modalCell(method),
                          _modalCell(status),
                          _modalCell(formatCurrency(total), alignRight: true, bold: true),
                          _modalCell(time, alignRight: true),
                        ],
                      );
                    }),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _modalHead(String label, {bool alignRight = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Text(
        label,
        textAlign: alignRight ? TextAlign.right : TextAlign.left,
        style: GoogleFonts.inter(fontSize: 10.5, fontWeight: FontWeight.w700, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }

  Widget _modalCell(String value, {bool bold = false, bool alignRight = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      child: Text(
        value,
        textAlign: alignRight ? TextAlign.right : TextAlign.left,
        style: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
          color: color ?? AppConstants.posTextDark,
          fontFeatures: const [FontFeature.tabularFigures()],
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }
}
