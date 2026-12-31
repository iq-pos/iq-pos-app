import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../printing/esc_pos.dart';
import '../services/print_gate.dart';
import '../services/receipt_service.dart';
import '../services/report_service.dart';
import '../services/settings_service.dart';
import '../services/today_report_background_service.dart';
import '../services/today_report_storage.dart';
import '../utils/api_error_helper.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/date_range_picker_popup.dart';
import '../widgets/report_normal_view.dart';
import '../widgets/thermal_receipt_preview.dart';
import 'pdf_viewer_screen.dart';

enum _ReportOption {
  todaysReport,
  productReport,
  categoryReport,
  hourlyReport,
}

enum _ReportViewMode {
  normal,
  receipt,
}

class _ReportNavMeta {
  final _ReportOption option;
  final String title;
  final String subtitle;
  final IconData icon;

  const _ReportNavMeta({
    required this.option,
    required this.title,
    required this.subtitle,
    required this.icon,
  });
}

const List<_ReportNavMeta> _kReportOptions = [
  _ReportNavMeta(
    option: _ReportOption.todaysReport,
    title: "Today's Report",
    subtitle: 'Full daily sales & cash reconciliation across all terminals',
    icon: Icons.today_rounded,
  ),
  _ReportNavMeta(
    option: _ReportOption.productReport,
    title: 'Product Report',
    subtitle: 'Category-wise product sales, refunds & net quantities',
    icon: Icons.inventory_2_rounded,
  ),
  _ReportNavMeta(
    option: _ReportOption.categoryReport,
    title: 'Category Report',
    subtitle: 'Continuous product sales & returns list with overall totals',
    icon: Icons.category_rounded,
  ),
  _ReportNavMeta(
    option: _ReportOption.hourlyReport,
    title: 'Hourly Report',
    subtitle: 'Hour-by-hour gross sales, GST, discounts, coupons & net sales',
    icon: Icons.schedule_rounded,
  ),
];

/// Dedicated Reports page accessible from header Settings → Reports.
///
/// Features a two-section layout:
/// - Left side: fixed list of report options (no dropdown)
/// - Right side: exact thermal receipt-style preview with vertical scroll & print
class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final ScrollController _receiptScrollController = ScrollController();
  final ScrollController _normalScrollController = ScrollController();

  _ReportOption _selectedOption = _ReportOption.todaysReport;
  // In-memory only: intentionally NOT persisted so reopening Reports always
  // resets to Normal View.
  _ReportViewMode _viewMode = _ReportViewMode.normal;
  ReportHeaderInfo _headerInfo =
      const ReportHeaderInfo(businessName: 'IQ Restaurant POS');

  bool _isLoading = true;
  bool _isPrinting = false;
  String? _errorMessage;
  String _printedAtStamp = '';

  // ── Date Range Filter state ──
  late DateTime _startDate;
  late DateTime _endDate;

  // ── Per-report background generation / preview state ──
  final Map<String, SavedTodayReportData> _viewedBgReportsByKey =
      <String, SavedTodayReportData>{};
  SavedTodayReportData? _pendingPostRenderDelete;

  // ── Today's Report state ──
  Map<String, dynamic>? _todaysSummary;

  // ── Product Report state ──
  String _productDate = '';
  List<Map<String, dynamic>> _productCategories = const [];
  Map<String, dynamic> _productSummary = const {};
  bool _showProductWithModifier = false;

  // ── Category Report state ──
  String _categoryDate = '';
  List<Map<String, dynamic>> _categoryCategories = const [];
  Map<String, dynamic> _categorySummary = const {};

  // ── Hourly Report state ──
  String _hourlyDate = '';
  List<Map<String, dynamic>> _hourlyRows = const [];
  Map<String, dynamic> _hourlySummary = const {};

  String _formatDateYMD(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  String _formatDateDMY(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$d-$m-$y';
  }

  String get _dateRangeQueryStart => _formatDateYMD(_startDate);
  String get _dateRangeQueryEnd => _formatDateYMD(_endDate);
  bool get _isMultiDayRange => _dateRangeQueryStart != _dateRangeQueryEnd;
  String get _dateDisplayLabel {
    return _isMultiDayRange
        ? '${_formatDateDMY(_startDate)}  →  ${_formatDateDMY(_endDate)}'
        : _formatDateDMY(_startDate);
  }

  String get _todayDateStr => ReportService.formatLocalDate(DateTime.now());

  DateTime? _parseDateYMD(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parts = raw.trim().split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  Future<bool> _confirmBackgroundGenerationPopup() async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        key: const Key('reports_over_10_days_dialog'),
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: AppConstants.posGreenLight,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppConstants.posGreenBorder),
              ),
              child: const Icon(
                Icons.hourglass_top_rounded,
                color: AppConstants.posGreenDark,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Background Report Generation',
                style: GoogleFonts.inter(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
        content: Text(
          'The selected date range is more than 10 days. The report will be generated in the background. We will notify you once it is completed.',
          style: GoogleFonts.inter(
            fontSize: 13.5,
            height: 1.5,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        actions: [
          OutlinedButton(
            key: const Key('bg_report_confirm_cancel_btn'),
            onPressed: () => Navigator.of(ctx).pop(false),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppConstants.posTextMedium,
              side: const BorderSide(color: AppConstants.posBorderMedium),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            key: const Key('bg_report_confirm_proceed_btn'),
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            child: const Text('Proceed'),
          ),
        ],
      ),
    );
    return confirmed == true;
  }

  PosReportType _toPosReportType(_ReportOption option) {
    switch (option) {
      case _ReportOption.todaysReport:
        return PosReportType.today;
      case _ReportOption.productReport:
        return PosReportType.products;
      case _ReportOption.categoryReport:
        return PosReportType.category;
      case _ReportOption.hourlyReport:
        return PosReportType.hourly;
    }
  }

  _ReportOption _fromPosReportType(PosReportType type) {
    switch (type) {
      case PosReportType.today:
        return _ReportOption.todaysReport;
      case PosReportType.products:
        return _ReportOption.productReport;
      case PosReportType.category:
        return _ReportOption.categoryReport;
      case PosReportType.hourly:
        return _ReportOption.hourlyReport;
    }
  }

  String _entryKeyFor(_ReportOption option, DateTime start, DateTime end) {
    return TodayReportBackgroundService.entryKey(
      _toPosReportType(option),
      _formatDateYMD(start),
      _formatDateYMD(end),
    );
  }

  void _clearSyncDataForOption(_ReportOption option) {
    switch (option) {
      case _ReportOption.todaysReport:
        _todaysSummary = null;
      case _ReportOption.productReport:
        _productDate = '';
        _productCategories = const [];
        _productSummary = const {};
      case _ReportOption.categoryReport:
        _categoryDate = '';
        _categoryCategories = const [];
        _categorySummary = const {};
      case _ReportOption.hourlyReport:
        _hourlyDate = '';
        _hourlyRows = const [];
        _hourlySummary = const {};
    }
  }

  bool _hasSyncDataForOption(_ReportOption option) {
    switch (option) {
      case _ReportOption.todaysReport:
        return _todaysSummary != null;
      case _ReportOption.productReport:
        return _productDate.isNotEmpty;
      case _ReportOption.categoryReport:
        return _categoryDate.isNotEmpty;
      case _ReportOption.hourlyReport:
        return _hourlyDate.isNotEmpty;
    }
  }

  Future<void> _pickDateRange() async {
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
          singleDateOnly: false,
        ),
      ),
    );

    if (picked == null || !mounted) return;

    final bg = TodayReportBackgroundService.instance;
    final currentType = _toPosReportType(_selectedOption);
    final days =
        TodayReportBackgroundService.countInclusiveDays(picked.start, picked.end);

    if (days > 10) {
      final proceed = await _confirmBackgroundGenerationPopup();
      if (!proceed || !mounted) return;

      bg.setSelectedRange(currentType, picked.start, picked.end);
      final newKey = _entryKeyFor(_selectedOption, picked.start, picked.end);
      setState(() {
        _startDate = picked.start;
        _endDate = picked.end;
        _errorMessage = null;
        _clearSyncDataForOption(_selectedOption);
        _viewedBgReportsByKey.remove(newKey);
        _isLoading = false;
      });
      await bg.startGeneration(
        reportType: currentType,
        startDate: picked.start,
        endDate: picked.end,
      );
      return;
    }

    bg.setSelectedRange(currentType, picked.start, picked.end);
    setState(() {
      _startDate = picked.start;
      _endDate = picked.end;
      _errorMessage = null;
    });
    await _refreshCurrentReport();
  }

  String _formatNowStamp() {
    final now = DateTime.now();
    final d = ReportService.formatLocalDate(now);
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    return '$d $hh:$mm';
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _startDate = DateTime(now.year, now.month, now.day);
    _endDate = DateTime(now.year, now.month, now.day);
    _printedAtStamp = _formatNowStamp();
    SettingsService.instance.syncRevision.addListener(_onExternalSettingsSync);
    TodayReportBackgroundService.instance.addListener(_onBgReportServiceChanged);
    _initScreen();
  }

  @override
  void dispose() {
    SettingsService.instance.syncRevision
        .removeListener(_onExternalSettingsSync);
    TodayReportBackgroundService.instance
        .removeListener(_onBgReportServiceChanged);
    if (TodayReportBackgroundService.instance.viewedFromNotification) {
      unawaited(TodayReportBackgroundService.instance.clearAfterViewing());
    }
    _receiptScrollController.dispose();
    _normalScrollController.dispose();
    super.dispose();
  }

  void _onExternalSettingsSync() {
    _loadHeaderInfo();
  }

  void _displayViewedBackgroundReport(SavedTodayReportData saved) {
    final targetOption = _fromPosReportType(saved.reportType);
    final sDate = _parseDateYMD(saved.startDate);
    final eDate = _parseDateYMD(saved.endDate);
    final key = TodayReportBackgroundService.entryKey(
      saved.reportType,
      saved.startDate,
      saved.endDate,
    );

    if (sDate != null && eDate != null) {
      TodayReportBackgroundService.instance.setSelectedRange(
        saved.reportType,
        sDate,
        eDate,
      );
    }

    _pendingPostRenderDelete = saved;

    setState(() {
      _selectedOption = targetOption;
      if (sDate != null) _startDate = sDate;
      if (eDate != null) _endDate = eDate;
      _viewedBgReportsByKey[key] = saved;
      _printedAtStamp = saved.printedAtLabel;
      _isLoading = false;
      _errorMessage = null;

      final label = saved.data['date']?.toString().trim().isNotEmpty == true
          ? saved.data['date'].toString().trim()
          : saved.dateLabel;

      switch (saved.reportType) {
        case PosReportType.today:
          _todaysSummary = Map<String, dynamic>.from(saved.summary);
        case PosReportType.products:
          _productDate = label;
          _productCategories = saved.categories;
          _productSummary = Map<String, dynamic>.from(saved.summary);
        case PosReportType.category:
          _categoryDate = label;
          _categoryCategories = saved.categories;
          _categorySummary = Map<String, dynamic>.from(saved.summary);
        case PosReportType.hourly:
          _hourlyDate = label;
          _hourlyRows = saved.hours
              .where((h) => AppConstants.parseInt(h['order_count']) > 0)
              .toList();
          _hourlySummary = Map<String, dynamic>.from(saved.summary);
      }
    });
  }

  void _onBgReportServiceChanged() {
    if (!mounted) return;
    final bg = TodayReportBackgroundService.instance;

    final pendingView = bg.pendingViewReport;
    if (pendingView != null &&
        _pendingPostRenderDelete?.jsonPath != pendingView.jsonPath &&
        _viewedBgReportsByKey[TodayReportBackgroundService.entryKey(
              pendingView.reportType,
              pendingView.startDate,
              pendingView.endDate,
            )]
                ?.jsonPath !=
            pendingView.jsonPath) {
      _displayViewedBackgroundReport(pendingView);
      return;
    }

    setState(() {
      final currentType = _toPosReportType(_selectedOption);
      final activeEntry = bg.entryFor(currentType, _startDate, _endDate);
      if (activeEntry != null &&
          (activeEntry.isGenerating ||
              activeEntry.status == TodayReportBgStatus.failed ||
              activeEntry.isReadyForView)) {
        _isLoading = false;
        _errorMessage = null;
      }
    });
  }

  Future<void> _initScreen() async {
    final bg = TodayReportBackgroundService.instance;
    unawaited(bg.restorePendingFromDisk());

    final pendingView = bg.pendingViewReport;
    if (pendingView != null) {
      await _loadHeaderInfo();
      if (!mounted) return;
      _displayViewedBackgroundReport(pendingView);
      return;
    }

    final currentType = _toPosReportType(_selectedOption);
    final savedRange = bg.selectedRangeFor(currentType);
    if (savedRange != null) {
      _startDate = savedRange.start;
      _endDate = savedRange.end;
    }

    final activeEntry = bg.entryFor(currentType, _startDate, _endDate);
    if (activeEntry != null &&
        (activeEntry.isGenerating ||
            activeEntry.status == TodayReportBgStatus.failed ||
            activeEntry.isReadyForView)) {
      await _loadHeaderInfo();
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = null;
      });
      return;
    }

    if (TodayReportBackgroundService.countInclusiveDays(_startDate, _endDate) >
        10) {
      await _loadHeaderInfo();
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = null;
      });
      return;
    }

    await Future.wait([
      _loadHeaderInfo(),
      _loadTodaysReport(),
    ]);
  }

  Future<void> _loadHeaderInfo() async {
    final results = await Future.wait<dynamic>([
      ReceiptService.resolveReportHeaderInfo(),
      SettingsService.instance.getOrderReceiptDisplaySettings(),
    ]);
    if (!mounted) return;
    final info = results[0] as ReportHeaderInfo;
    final receiptDisplay = results[1] as OrderReceiptDisplaySettings;
    setState(() {
      _headerInfo = info;
      _showProductWithModifier = receiptDisplay.showProductWithModifier;
    });
  }

  // ══════════════════════════════════════════════════════
  //  REPORT LOADERS
  // ══════════════════════════════════════════════════════

  Future<void> _loadTodaysReport() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _printedAtStamp = _formatNowStamp();
    });

    final res = await ReportService.instance.fetchTodaysReport(
      startDate: _dateRangeQueryStart,
      endDate: _dateRangeQueryEnd,
    );
    if (!mounted) return;

    if (res['success'] == true && res['summary'] is Map) {
      setState(() {
        _isLoading = false;
        _todaysSummary = Map<String, dynamic>.from(res['summary'] as Map);
      });
    } else {
      ApiErrorToaster.showIfStandardFailure(context, result: res);
      setState(() {
        _isLoading = false;
        _todaysSummary = null;
        _errorMessage = ApiErrorHelper.sanitizeFailureMessage(
          res['message']?.toString(),
        );
      });
    }
  }

  Future<void> _loadProductReport() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _printedAtStamp = _formatNowStamp();
    });

    final res = await ReportService.instance.fetchProductReport(
      startDate: _dateRangeQueryStart,
      endDate: _dateRangeQueryEnd,
    );
    if (!mounted) return;

    if (res['success'] == true) {
      final rawCats = res['categories'] as List? ?? [];
      final cats = rawCats
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final rawSum = res['summary'];
      final sum =
          rawSum is Map ? Map<String, dynamic>.from(rawSum) : <String, dynamic>{};

      setState(() {
        _isLoading = false;
        _productDate = res['date']?.toString() ?? _dateDisplayLabel;
        _productCategories = cats;
        _productSummary = sum;
      });
    } else {
      ApiErrorToaster.showIfStandardFailure(context, result: res);
      setState(() {
        _isLoading = false;
        _productCategories = const [];
        _productSummary = const {};
        _errorMessage = ApiErrorHelper.sanitizeFailureMessage(
          res['message']?.toString(),
        );
      });
    }
  }

  Future<void> _loadHourlyReport() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _printedAtStamp = _formatNowStamp();
    });

    final res = await ReportService.instance.fetchHourlyReport(
      startDate: _dateRangeQueryStart,
      endDate: _dateRangeQueryEnd,
    );
    if (!mounted) return;

    if (res['success'] == true) {
      final rawHours = res['hours'] as List? ?? [];
      final hours = rawHours
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .where((h) => AppConstants.parseInt(h['order_count']) > 0)
          .toList();
      final rawSum = res['summary'];
      final sum =
          rawSum is Map ? Map<String, dynamic>.from(rawSum) : <String, dynamic>{};

      setState(() {
        _isLoading = false;
        _hourlyDate = res['date']?.toString() ?? _dateDisplayLabel;
        _hourlyRows = hours;
        _hourlySummary = sum;
      });
    } else {
      ApiErrorToaster.showIfStandardFailure(context, result: res);
      setState(() {
        _isLoading = false;
        _hourlyRows = const [];
        _hourlySummary = const {};
        _errorMessage = ApiErrorHelper.sanitizeFailureMessage(
          res['message']?.toString(),
        );
      });
    }
  }

  Future<void> _loadCategoryReport() async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _printedAtStamp = _formatNowStamp();
    });

    final res = await ReportService.instance.fetchCategoryReport(
      startDate: _dateRangeQueryStart,
      endDate: _dateRangeQueryEnd,
    );
    if (!mounted) return;

    if (res['success'] == true) {
      final rawCats = res['categories'] as List? ?? [];
      final cats = rawCats
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final rawSum = res['summary'];
      final sum =
          rawSum is Map ? Map<String, dynamic>.from(rawSum) : <String, dynamic>{};

      setState(() {
        _isLoading = false;
        _categoryDate = res['date']?.toString() ?? _dateDisplayLabel;
        _categoryCategories = cats;
        _categorySummary = sum;
      });
    } else {
      ApiErrorToaster.showIfStandardFailure(context, result: res);
      setState(() {
        _isLoading = false;
        _categoryCategories = const [];
        _categorySummary = const {};
        _errorMessage = ApiErrorHelper.sanitizeFailureMessage(
          res['message']?.toString(),
        );
      });
    }
  }

  // ══════════════════════════════════════════════════════
  //  OPTION SELECTION
  // ══════════════════════════════════════════════════════

  Future<void> _onSelectOption(_ReportOption option) async {
    final bg = TodayReportBackgroundService.instance;
    final prevType = _toPosReportType(_selectedOption);
    bg.setSelectedRange(prevType, _startDate, _endDate);

    final newType = _toPosReportType(option);
    final savedRange = bg.selectedRangeFor(newType);
    final prevDays =
        TodayReportBackgroundService.countInclusiveDays(_startDate, _endDate);

    late DateTime nextStart;
    late DateTime nextEnd;
    if (savedRange != null) {
      nextStart = savedRange.start;
      nextEnd = savedRange.end;
    } else if (prevDays <= 10) {
      nextStart = _startDate;
      nextEnd = _endDate;
    } else {
      final now = DateTime.now();
      nextStart = DateTime(now.year, now.month, now.day);
      nextEnd = nextStart;
    }

    bg.setSelectedRange(newType, nextStart, nextEnd);

    setState(() {
      _selectedOption = option;
      _startDate = nextStart;
      _endDate = nextEnd;
      _errorMessage = null;
    });

    if (_receiptScrollController.hasClients) {
      _receiptScrollController.jumpTo(0);
    }
    if (_normalScrollController.hasClients) {
      _normalScrollController.jumpTo(0);
    }

    final activeEntry = bg.entryFor(newType, nextStart, nextEnd);
    if (activeEntry != null &&
        (activeEntry.isGenerating ||
            activeEntry.status == TodayReportBgStatus.failed ||
            activeEntry.isReadyForView)) {
      if (activeEntry.isReadyForView) {
        _clearSyncDataForOption(option);
      }
      setState(() {
        _isLoading = false;
      });
      return;
    }

    final nextKey = _entryKeyFor(option, nextStart, nextEnd);
    if (_viewedBgReportsByKey.containsKey(nextKey) &&
        _hasSyncDataForOption(option)) {
      setState(() {
        _isLoading = false;
      });
      return;
    }

    final nextDays =
        TodayReportBackgroundService.countInclusiveDays(nextStart, nextEnd);
    if (nextDays > 10) {
      _clearSyncDataForOption(option);
      setState(() {
        _isLoading = false;
      });
      return;
    }

    switch (option) {
      case _ReportOption.todaysReport:
        await _loadTodaysReport();
      case _ReportOption.productReport:
        await _loadProductReport();
      case _ReportOption.categoryReport:
        await _loadCategoryReport();
      case _ReportOption.hourlyReport:
        await _loadHourlyReport();
    }
  }

  Future<void> _refreshCurrentReport() async {
    final bg = TodayReportBackgroundService.instance;
    final currentType = _toPosReportType(_selectedOption);
    final activeEntry = bg.entryFor(currentType, _startDate, _endDate);
    if (activeEntry != null && activeEntry.isGenerating) return;

    final days =
        TodayReportBackgroundService.countInclusiveDays(_startDate, _endDate);
    if (days > 10) {
      if (activeEntry != null &&
          activeEntry.status == TodayReportBgStatus.failed) {
        setState(() {
          _errorMessage = null;
          _isLoading = false;
        });
        await bg.retryEntry(activeEntry.key);
        return;
      }

      final proceed = await _confirmBackgroundGenerationPopup();
      if (!proceed || !mounted) return;
      final currentKey = _entryKeyFor(_selectedOption, _startDate, _endDate);
      setState(() {
        _errorMessage = null;
        _clearSyncDataForOption(_selectedOption);
        _viewedBgReportsByKey.remove(currentKey);
        _isLoading = false;
      });
      await bg.startGeneration(
        reportType: currentType,
        startDate: _startDate,
        endDate: _endDate,
      );
      return;
    }

    final currentKey = _entryKeyFor(_selectedOption, _startDate, _endDate);
    _viewedBgReportsByKey.remove(currentKey);
    await _loadHeaderInfo();
    if (!mounted) return;
    switch (_selectedOption) {
      case _ReportOption.todaysReport:
        await _loadTodaysReport();
      case _ReportOption.productReport:
        await _loadProductReport();
      case _ReportOption.categoryReport:
        await _loadCategoryReport();
      case _ReportOption.hourlyReport:
        await _loadHourlyReport();
    }
  }

  Future<void> _viewBackgroundReportEntry(BgReportEntry entry) async {
    final bg = TodayReportBackgroundService.instance;
    final saved = await bg.prepareReportForViewing(entry.key);
    if (!mounted) return;
    if (saved == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Generated report data could not be found in local storage.',
            style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          backgroundColor: AppConstants.posRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    _displayViewedBackgroundReport(saved);
  }

  Future<void> _openSavedPdfReportsDialog() async {
    await showDialog<void>(
      context: context,
      builder: (_) => _SavedPdfReportsDialog(
        onPreviewJsonReport: (entry) =>
            unawaited(_viewBackgroundReportEntry(entry)),
      ),
    );
  }

  // ══════════════════════════════════════════════════════
  //  RECEIPT LINE GENERATION & PRINTING
  // ══════════════════════════════════════════════════════

  bool get _hasReportData {
    switch (_selectedOption) {
      case _ReportOption.todaysReport:
        return _todaysSummary != null;
      case _ReportOption.productReport:
        return _productDate.isNotEmpty;
      case _ReportOption.categoryReport:
        return _categoryDate.isNotEmpty;
      case _ReportOption.hourlyReport:
        return _hourlyDate.isNotEmpty;
    }
  }

  List<ThermalReceiptLine> _buildPreviewLines() {
    switch (_selectedOption) {
      case _ReportOption.todaysReport:
        if (_todaysSummary == null) return const [];
        return buildShiftZReportLines(
          businessName: _headerInfo.businessName,
          address: _headerInfo.address,
          addrLine1: _headerInfo.addrLine1,
          addrLine2: _headerInfo.addrLine2,
          phoneNumber: _headerInfo.phoneNumber,
          summary: _todaysSummary!,
          paperSize: _headerInfo.paperSize,
          includeDetailedRevenue: true,
          isTodaysReport: true,
        );
      case _ReportOption.productReport:
        if (_productDate.isEmpty) return const [];
        return buildProductReportLines(
          businessName: _headerInfo.businessName,
          address: _headerInfo.address,
          addrLine1: _headerInfo.addrLine1,
          addrLine2: _headerInfo.addrLine2,
          phoneNumber: _headerInfo.phoneNumber,
          targetDate: _productDate,
          categories: _productCategories,
          summary: _productSummary,
          paperSize: _headerInfo.paperSize,
          printedAt: _printedAtStamp,
          showProductWithModifier: _showProductWithModifier,
        );
      case _ReportOption.categoryReport:
        if (_categoryDate.isEmpty) return const [];
        return buildCategoryReportLines(
          businessName: _headerInfo.businessName,
          address: _headerInfo.address,
          addrLine1: _headerInfo.addrLine1,
          addrLine2: _headerInfo.addrLine2,
          phoneNumber: _headerInfo.phoneNumber,
          targetDate: _categoryDate,
          categories: _categoryCategories,
          summary: _categorySummary,
          paperSize: _headerInfo.paperSize,
          printedAt: _printedAtStamp,
        );
      case _ReportOption.hourlyReport:
        if (_hourlyDate.isEmpty) return const [];
        return buildHourlyReportLines(
          businessName: _headerInfo.businessName,
          address: _headerInfo.address,
          addrLine1: _headerInfo.addrLine1,
          addrLine2: _headerInfo.addrLine2,
          phoneNumber: _headerInfo.phoneNumber,
          targetDate: _hourlyDate,
          hours: _hourlyRows,
          summary: _hourlySummary,
          paperSize: _headerInfo.paperSize,
          printedAt: _printedAtStamp,
        );
    }
  }

  Future<void> _handlePrint() async {
    if (!ReceiptService.canPrintHere) {
      PrintGate.explain(context);
      return;
    }
    if (!_hasReportData || _isPrinting) return;

    setState(() => _isPrinting = true);
    try {
      final res = switch (_selectedOption) {
        _ReportOption.todaysReport =>
          await ReceiptService.printShiftZReportResult(
            summary: _todaysSummary!,
            includeDetailedRevenue: true,
            isTodaysReport: true,
          ),
        _ReportOption.productReport =>
          await ReceiptService.printProductReportResult(
            targetDate: _productDate,
            categories: _productCategories,
            summary: _productSummary,
            printedAt: _printedAtStamp,
            showProductWithModifier: _showProductWithModifier,
          ),
        _ReportOption.categoryReport =>
          await ReceiptService.printCategoryReportResult(
            targetDate: _categoryDate,
            categories: _categoryCategories,
            summary: _categorySummary,
            printedAt: _printedAtStamp,
          ),
        _ReportOption.hourlyReport =>
          await ReceiptService.printHourlyReportResult(
            targetDate: _hourlyDate,
            hours: _hourlyRows,
            summary: _hourlySummary,
            printedAt: _printedAtStamp,
          ),
      };

      if (!mounted) return;
      final meta = _kReportOptions.firstWhere((e) => e.option == _selectedOption);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res.success
                ? '${meta.title} sent to ${res.printerName ?? 'printer'}.'
                : (res.error ??
                    'Could not print ${meta.title}. Verify printer connectivity.'),
          ),
          backgroundColor:
              res.success ? AppConstants.posGreen : AppConstants.posRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isPrinting = false);
      }
    }
  }

  // ══════════════════════════════════════════════════════
  //  UI LAYOUT
  // ══════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppConstants.posBackground,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 720;
          if (!isWide) {
            return Column(
              children: [
                _buildOptionsStrip(),
                _buildRightHeader(constraints.maxWidth),
                Expanded(child: _buildPreviewBody()),
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 288,
                      child: _buildLeftHeader(),
                    ),
                    Expanded(
                      child: _buildRightHeader(constraints.maxWidth - 288),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildLeftOptionsBody(),
                    Expanded(child: _buildPreviewBody()),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLeftHeader() {
    return Container(
      key: const Key('reports_left_header'),
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          right: BorderSide(color: AppConstants.posBorder),
          bottom: BorderSide(color: AppConstants.posBorder),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppConstants.posGreenBorder),
            ),
            child: const Icon(
              Icons.summarize_rounded,
              color: AppConstants.posGreenDark,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Reports',
                  style: GoogleFonts.inter(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                Text(
                  'Select a report to preview',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: AppConstants.posTextLight,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLeftOptionsBody() {
    return Container(
      width: 288,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          right: BorderSide(color: AppConstants.posBorder),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.all(14),
              itemCount: _kReportOptions.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, index) =>
                  _buildOptionTile(_kReportOptions[index]),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: const BoxDecoration(
              color: Color(0xFFF9FAFB),
              border: Border(top: BorderSide(color: AppConstants.posBorder)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.calendar_today_rounded,
                  size: 14,
                  color: AppConstants.posTextMedium,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'System Date: $_todayDateStr',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOptionsStrip() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppConstants.posBorder)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final meta in _kReportOptions) ...[
              _buildCompactOptionChip(meta),
              const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCompactOptionChip(_ReportNavMeta meta) {
    final isSelected = _selectedOption == meta.option;
    final bg = TodayReportBackgroundService.instance;
    final metaType = _toPosReportType(meta.option);
    final isGeneratingThis = bg.isGeneratingType(metaType);
    final hasReadyThis = bg.hasReadyForType(metaType);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _onSelectOption(meta.option),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color:
                isSelected ? AppConstants.posGreenLight : const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected
                  ? AppConstants.posGreen
                  : AppConstants.posBorderMedium,
              width: isSelected ? 1.5 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                meta.icon,
                size: 17,
                color: isSelected
                    ? AppConstants.posGreenDark
                    : AppConstants.posTextMedium,
              ),
              const SizedBox(width: 8),
              Text(
                meta.title,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  color: isSelected
                      ? AppConstants.posGreenDark
                      : AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              if (isGeneratingThis) ...[
                const SizedBox(width: 6),
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppConstants.posGreenDark,
                  ),
                ),
              ] else if (hasReadyThis) ...[
                const SizedBox(width: 6),
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: AppConstants.posGreen,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOptionTile(_ReportNavMeta meta) {
    final isSelected = _selectedOption == meta.option;
    final bg = TodayReportBackgroundService.instance;
    final metaType = _toPosReportType(meta.option);
    final isGeneratingThis = bg.isGeneratingType(metaType);
    final hasReadyThis = bg.hasReadyForType(metaType);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => _onSelectOption(meta.option),
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isSelected ? AppConstants.posGreenLight : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color:
                  isSelected ? AppConstants.posGreen : AppConstants.posBorder,
              width: isSelected ? 1.5 : 1,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: isSelected
                      ? AppConstants.posGreen
                      : const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  meta.icon,
                  size: 19,
                  color: isSelected ? Colors.white : AppConstants.posTextMedium,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            meta.title,
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: isSelected
                                  ? AppConstants.posGreenDark
                                  : AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                        if (isGeneratingThis)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF3C7),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'Generating',
                              style: GoogleFonts.inter(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: const Color(0xFF92400E),
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          )
                        else if (hasReadyThis)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppConstants.posGreenLight,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: AppConstants.posGreenBorder,
                              ),
                            ),
                            child: Text(
                              'Ready',
                              style: GoogleFonts.inter(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posGreenDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      meta.subtitle,
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        height: 1.35,
                        color: AppConstants.posTextLight,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDateRangeSelector() {
    final hasRange = _isMultiDayRange;
    final label = _dateDisplayLabel;
    final disabled = _isLoading;

    return MouseRegion(
      cursor: disabled ? SystemMouseCursors.basic : SystemMouseCursors.click,
      child: GestureDetector(
        key: const ValueKey('reports_date_range_selector'),
        onTap: disabled ? null : _pickDateRange,
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: hasRange ? AppConstants.posGreenLight : AppConstants.posSurface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: hasRange
                  ? AppConstants.posGreen
                  : AppConstants.posGreenBorder,
              width: hasRange ? 1.5 : 1,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.date_range_rounded,
                size: 17,
                color: AppConstants.posGreenDark,
              ),
              const SizedBox(width: 9),
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextDark,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(width: 9),
              const Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 21,
                color: AppConstants.posGreenDark,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildViewModeToggle() {
    final isNormal = _viewMode == _ReportViewMode.normal;
    return Container(
      key: const Key('reports_view_toggle'),
      height: 40,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppConstants.posBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildViewModeOption(
            key: const Key('reports_view_normal_btn'),
            icon: Icons.view_agenda_outlined,
            label: 'Normal View',
            selected: isNormal,
            onTap: () {
              if (_viewMode != _ReportViewMode.normal) {
                setState(() => _viewMode = _ReportViewMode.normal);
              }
            },
          ),
          _buildViewModeOption(
            key: const Key('reports_view_receipt_btn'),
            icon: Icons.receipt_long_rounded,
            label: 'Receipt View',
            selected: !isNormal,
            onTap: () {
              if (_viewMode != _ReportViewMode.receipt) {
                setState(() => _viewMode = _ReportViewMode.receipt);
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildViewModeOption({
    required Key key,
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final targetColor =
        selected ? AppConstants.posGreenDark : AppConstants.posTextMedium;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          height: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
            color: selected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: selected ? AppConstants.posGreenBorder : Colors.transparent,
            ),
            boxShadow: selected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 4,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : const [],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              TweenAnimationBuilder<Color?>(
                tween: ColorTween(end: targetColor),
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                builder: (context, color, _) => Icon(
                  icon,
                  size: 15,
                  color: color ?? targetColor,
                ),
              ),
              const SizedBox(width: 6),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  color: targetColor,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                child: Text(label),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRightHeader(double availableWidth) {
    final activeMeta =
        _kReportOptions.firstWhere((e) => e.option == _selectedOption);
    final bg = TodayReportBackgroundService.instance;
    final currentType = _toPosReportType(_selectedOption);
    final currentBgEntry = bg.entryFor(currentType, _startDate, _endDate);
    final currentEntryGenerating = currentBgEntry?.isGenerating ?? false;

    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              activeMeta.title,
              style: GoogleFonts.inter(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) => FadeTransition(
                opacity: animation,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.92, end: 1.0).animate(animation),
                  child: child,
                ),
              ),
              child: _viewMode == _ReportViewMode.receipt
                  ? Container(
                      key: const ValueKey('reports_receipt_format_badge'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppConstants.posGreenLight,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: AppConstants.posGreenBorder),
                      ),
                      child: Text(
                        _headerInfo.paperSize == PaperSize.mm58
                            ? '58mm Receipt Format'
                            : '80mm Receipt Format',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    )
                  : const SizedBox.shrink(
                      key: ValueKey('reports_receipt_format_badge_empty'),
                    ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 200),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.centerLeft,
            children: [
              ...previousChildren,
              ?currentChild,
            ],
          ),
          child: Text(
            'Date: $_dateDisplayLabel  •  ${_viewMode == _ReportViewMode.normal ? 'Normal View' : 'Receipt Preview'}',
            key: ValueKey('reports_subtitle_${_viewMode.name}_$_dateDisplayLabel'),
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AppConstants.posTextLight,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ],
    );

    final controlsBlock = Align(
      key: const Key('reports_right_corner_actions'),
      alignment: Alignment.centerRight,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.end,
        runAlignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _buildViewModeToggle(),
          _buildDateRangeSelector(),
          SizedBox(
            height: 40,
            child: OutlinedButton.icon(
              key: const Key('reports_refresh_btn'),
              onPressed: _isLoading ? null : _refreshCurrentReport,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: Text(
                'Refresh',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppConstants.posGreenDark,
                backgroundColor: AppConstants.posGreenLight,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                side: const BorderSide(color: AppConstants.posGreenBorder),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 40,
            child: ElevatedButton.icon(
              key: const Key('reports_print_btn'),
              onPressed: (_hasReportData &&
                      !_isLoading &&
                      !_isPrinting &&
                      !currentEntryGenerating)
                  ? _handlePrint
                  : null,
              icon: _isPrinting
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.print_rounded, size: 17),
              label: Text(
                _isPrinting ? 'Printing...' : 'Print Report',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppConstants.posGreen,
                foregroundColor: Colors.white,
                disabledBackgroundColor: _isPrinting
                    ? AppConstants.posGreen.withValues(alpha: 0.85)
                    : const Color(0xFFE5E7EB),
                disabledForegroundColor: _isPrinting
                    ? Colors.white
                    : const Color(0xFF9CA3AF),
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 40,
            child: ElevatedButton.icon(
              key: const Key('reports_view_report_btn'),
              onPressed: _openSavedPdfReportsDialog,
              icon: const Icon(Icons.visibility_rounded, size: 17),
              label: Text(
                'View Report',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0F172A),
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    final sideBySide = availableWidth >= 780;

    return Container(
      key: const Key('reports_right_header'),
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppConstants.posBorder)),
      ),
      child: sideBySide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: titleBlock),
                const SizedBox(width: 12),
                Flexible(
                  flex: 2,
                  child: controlsBlock,
                ),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                titleBlock,
                const SizedBox(height: 10),
                controlsBlock,
              ],
            ),
    );
  }

  Widget _buildPreviewBody() {
    final bg = TodayReportBackgroundService.instance;
    final currentType = _toPosReportType(_selectedOption);
    final activeEntry = bg.entryFor(currentType, _startDate, _endDate);

    if (activeEntry != null && activeEntry.isGenerating) {
      return Center(
        child: Container(
          key: const Key('reports_bg_generation_loader'),
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppConstants.posGreenBorder),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 44,
                height: 44,
                child: CircularProgressIndicator(
                  color: AppConstants.posGreen,
                  strokeWidth: 3.5,
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'Generating ${currentType.displayName} in background...',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 8),
              Text(
                activeEntry.progress > 0
                    ? 'Range: $_dateDisplayLabel  •  ${activeEntry.progress}% complete'
                    : 'Range: $_dateDisplayLabel  •  Preparing report...',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posGreenDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 8),
              Text(
                'You can switch to other POS screens or other reports while generation continues. We will notify you once it completes.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  height: 1.45,
                  color: AppConstants.posTextLight,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      );
    }

    if (activeEntry != null &&
        activeEntry.status == TodayReportBgStatus.failed &&
        !_hasSyncDataForOption(_selectedOption) &&
        _errorMessage == null) {
      return Center(
        child: Container(
          key: const Key('reports_bg_failed_card'),
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppConstants.posBorder),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 40,
                color: AppConstants.posRed,
              ),
              const SizedBox(height: 12),
              Text(
                ApiErrorHelper.sanitizeFailureMessage(activeEntry.errorMessage),
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                key: const Key('reports_bg_retry_btn'),
                onPressed: () => unawaited(bg.retryEntry(activeEntry.key)),
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('Retry'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (activeEntry != null &&
        activeEntry.isReadyForView &&
        !_hasSyncDataForOption(_selectedOption)) {
      final completed = activeEntry.completedReport!;
      return Center(
        child: Container(
          key: const Key('reports_bg_ready_card'),
          constraints: const BoxConstraints(maxWidth: 430),
          padding: const EdgeInsets.all(26),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppConstants.posGreenBorder),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.check_circle_rounded,
                  color: AppConstants.posGreen,
                  size: 28,
                ),
              ),
              const SizedBox(height: 14),
              Text(
                '${currentType.displayName} Ready',
                style: GoogleFonts.inter(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 6),
              Text(
                '${completed.startDate} to ${completed.endDate}\nSaved: ${completed.pdfFileName}',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  height: 1.45,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                key: const Key('reports_ready_card_view_btn'),
                onPressed: () =>
                    unawaited(_viewBackgroundReportEntry(activeEntry)),
                icon: const Icon(Icons.visibility_rounded, size: 16),
                label: const Text('View Report'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  foregroundColor: Colors.white,
                  elevation: 0,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppConstants.posGreen),
      );
    }

    if (_errorMessage != null) {
      return Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppConstants.posBorder),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 40,
                color: AppConstants.posRed,
              ),
              const SizedBox(height: 12),
              Text(
                _errorMessage!,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _refreshCurrentReport,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('Retry'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final lines = _buildPreviewLines();
    if (lines.isEmpty) {
      if (TodayReportBackgroundService.countInclusiveDays(
              _startDate, _endDate) >
          10) {
        return Center(
          child: Container(
            key: const Key('reports_long_range_prompt_card'),
            constraints: const BoxConstraints(maxWidth: 420),
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppConstants.posBorder),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.date_range_rounded,
                  size: 38,
                  color: AppConstants.posGreenDark,
                ),
                const SizedBox(height: 12),
                Text(
                  'Selected range $_dateDisplayLabel exceeds 10 days.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 6),
                Text(
                  'Generate ${currentType.displayName} in the background to view its report and PDF.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 16),
                ElevatedButton.icon(
                  key: const Key('reports_long_range_generate_btn'),
                  onPressed: _refreshCurrentReport,
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Generate in Background'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppConstants.posGreen,
                    foregroundColor: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        );
      }
      return Center(
        child: Text(
          'No report data available.',
          style: GoogleFonts.inter(
            fontSize: 13.5,
            color: AppConstants.posTextLight,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      );
    }

    final pendingDelete = _pendingPostRenderDelete;
    if (pendingDelete != null && pendingDelete.reportType == currentType) {
      _pendingPostRenderDelete = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          TodayReportBackgroundService.instance
              .markReportViewedAndDeleteTempJson(pendingDelete),
        );
      });
    }

    final isNormal = _viewMode == _ReportViewMode.normal;
    // Key strictly on view mode (not report type) so `_normalScrollController`
    // and `_receiptScrollController` are never attached to two ScrollViews
    // simultaneously during AnimatedSwitcher crossfades.
    final activeChild = KeyedSubtree(
      key: ValueKey('report_mode_${_viewMode.name}'),
      child: isNormal
          ? _buildNormalReportView()
          : ThermalReceiptPreview(
              lines: lines,
              paperSize: _headerInfo.paperSize,
              scrollController: _receiptScrollController,
              logoBytes: _headerInfo.logoBytes,
            ),
    );

    return AnimatedSwitcher(
      key: const Key('reports_view_switcher'),
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 220),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.expand,
        alignment: Alignment.topCenter,
        children: [
          ...previousChildren,
          ?currentChild,
        ],
      ),
      transitionBuilder: (child, animation) {
        final keyStr = child.key is ValueKey<String>
            ? (child.key as ValueKey<String>).value
            : '';
        final childIsNormal = keyStr.endsWith('_normal');
        final slideBegin =
            childIsNormal ? const Offset(-0.025, 0) : const Offset(0.025, 0);
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: slideBegin,
              end: Offset.zero,
            ).animate(animation),
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.985, end: 1.0).animate(animation),
              child: child,
            ),
          ),
        );
      },
      child: activeChild,
    );
  }

  Widget _buildNormalReportView() {
    switch (_selectedOption) {
      case _ReportOption.todaysReport:
        return TodayReportNormalView(
          headerInfo: _headerInfo,
          summary: _todaysSummary!,
          scrollController: _normalScrollController,
        );
      case _ReportOption.productReport:
        return ProductReportNormalView(
          headerInfo: _headerInfo,
          targetDate: _productDate,
          printedAt: _printedAtStamp,
          categories: _productCategories,
          summary: _productSummary,
          showProductWithModifier: _showProductWithModifier,
          scrollController: _normalScrollController,
        );
      case _ReportOption.categoryReport:
        return CategoryReportNormalView(
          headerInfo: _headerInfo,
          targetDate: _categoryDate,
          printedAt: _printedAtStamp,
          categories: _categoryCategories,
          summary: _categorySummary,
          scrollController: _normalScrollController,
        );
      case _ReportOption.hourlyReport:
        return HourlyReportNormalView(
          headerInfo: _headerInfo,
          targetDate: _hourlyDate,
          printedAt: _printedAtStamp,
          hours: _hourlyRows,
          summary: _hourlySummary,
          scrollController: _normalScrollController,
        );
    }
  }
}

/// Modal dialog opened by the permanent **View Report** button on [ReportsScreen].
///
/// Groups all locally downloaded PDFs under the four report categories:
/// - Today's Report
/// - Product Report
/// - Category Report
/// - Hourly Report
/// showing newest generated PDFs first with date range and generation date/time,
/// and opens any selected PDF inside [PdfViewerScreen].
class _SavedPdfReportsDialog extends StatefulWidget {
  final ValueChanged<BgReportEntry>? onPreviewJsonReport;

  const _SavedPdfReportsDialog({
    this.onPreviewJsonReport,
  });

  @override
  State<_SavedPdfReportsDialog> createState() => _SavedPdfReportsDialogState();
}

class _SavedPdfReportsDialogState extends State<_SavedPdfReportsDialog> {
  bool _isLoading = true;
  List<SavedPdfReportItem> _items = const [];
  String _bgFingerprint = '';

  @override
  void initState() {
    super.initState();
    _bgFingerprint = _computeBgFingerprint();
    TodayReportBackgroundService.instance.addListener(_onBackgroundUpdated);
    unawaited(_loadReports());
  }

  @override
  void dispose() {
    TodayReportBackgroundService.instance.removeListener(_onBackgroundUpdated);
    super.dispose();
  }

  String _computeBgFingerprint() {
    final ready = TodayReportBackgroundService.instance.readyEntries;
    return '${ready.length}|${ready.map((e) => e.updatedAt.millisecondsSinceEpoch).join(',')}';
  }

  void _onBackgroundUpdated() {
    final next = _computeBgFingerprint();
    if (next == _bgFingerprint) return;
    _bgFingerprint = next;
    unawaited(_loadReports());
  }

  Future<void> _loadReports() async {
    try {
      final list = await TodayReportStorage.instance.listSavedPdfReports();
      if (!mounted) return;
      setState(() {
        _items = list;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _isLoading = false);
    }
  }

  IconData _iconForType(PosReportType type) {
    switch (type) {
      case PosReportType.today:
        return Icons.today_rounded;
      case PosReportType.products:
        return Icons.inventory_2_rounded;
      case PosReportType.category:
        return Icons.category_rounded;
      case PosReportType.hourly:
        return Icons.schedule_rounded;
    }
  }

  BgReportEntry? _matchingReadyEntry(SavedPdfReportItem item) {
    for (final entry in TodayReportBackgroundService.instance.readyEntries) {
      final completed = entry.completedReport;
      if (completed != null && completed.pdfPath == item.filePath) {
        return entry;
      }
    }
    return null;
  }

  Future<void> _openPdf(SavedPdfReportItem item) async {
    if (!File(item.filePath).existsSync()) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'PDF file "${item.fileName}" could not be found on disk.',
            style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          backgroundColor: AppConstants.posRed,
          behavior: SnackBarBehavior.floating,
        ),
      );
      await _loadReports();
      return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PdfViewerScreen(
          filePath: item.filePath,
          title: item.fileName,
        ),
      ),
    );
    if (mounted) {
      await _loadReports();
    }
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context).size;
    final dialogWidth = (media.width * 0.72).clamp(440.0, 760.0);
    final maxBodyHeight = (media.height * 0.65).clamp(280.0, 560.0);

    final Map<PosReportType, List<SavedPdfReportItem>> grouped = {
      for (final type in PosReportType.values) type: <SavedPdfReportItem>[],
    };
    for (final item in _items) {
      grouped[item.reportType]!.add(item);
    }

    return AlertDialog(
      key: const Key('reports_saved_pdf_dialog'),
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      titlePadding: const EdgeInsets.fromLTRB(22, 18, 16, 12),
      contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 14),
      title: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppConstants.posGreenBorder),
            ),
            child: const Icon(
              Icons.picture_as_pdf_rounded,
              color: AppConstants.posGreenDark,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Saved PDF Reports',
                  style: GoogleFonts.inter(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                Text(
                  'IQ POS/Reports  •  ${_items.length} ${_items.length == 1 ? 'report' : 'reports'} saved',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: AppConstants.posTextLight,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          IconButton(
            key: const Key('saved_pdf_dialog_close_btn'),
            tooltip: 'Close',
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, color: AppConstants.posTextLight),
          ),
        ],
      ),
      content: SizedBox(
        width: dialogWidth,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxBodyHeight),
          child: _isLoading
              ? const SizedBox(
                  height: 180,
                  child: Center(
                    child: CircularProgressIndicator(color: AppConstants.posGreen),
                  ),
                )
              : SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: List.generate(PosReportType.values.length, (catIdx) {
                    final type = PosReportType.values[catIdx];
                    final catItems = grouped[type] ?? const <SavedPdfReportItem>[];
                    return Container(
                      key: Key('saved_pdf_category_${type.apiValue}'),
                      margin: catIdx == PosReportType.values.length - 1
                          ? EdgeInsets.zero
                          : const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppConstants.posBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                _iconForType(type),
                                size: 18,
                                color: AppConstants.posGreenDark,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  type.displayName,
                                  style: GoogleFonts.inter(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: AppConstants.posTextDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: catItems.isNotEmpty
                                      ? AppConstants.posGreenLight
                                      : Colors.white,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: catItems.isNotEmpty
                                        ? AppConstants.posGreenBorder
                                        : AppConstants.posBorder,
                                  ),
                                ),
                                child: Text(
                                  '${catItems.length} ${catItems.length == 1 ? 'PDF' : 'PDFs'}',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: catItems.isNotEmpty
                                        ? AppConstants.posGreenDark
                                        : AppConstants.posTextLight,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (catItems.isEmpty)
                            Text(
                              'No PDF reports saved in ${type.displayName} yet.',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppConstants.posTextLight,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            )
                          else
                            Column(
                              children: List.generate(catItems.length, (idx) {
                                final item = catItems[idx];
                                final readyEntry = _matchingReadyEntry(item);
                                return Container(
                                  key: Key('saved_pdf_item_${type.apiValue}_$idx'),
                                  margin: idx == catItems.length - 1
                                      ? EdgeInsets.zero
                                      : const EdgeInsets.only(bottom: 8),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: AppConstants.posBorder),
                                  ),
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () => _openPdf(item),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 10,
                                      ),
                                      child: Row(
                                        children: [
                                          Container(
                                            width: 34,
                                            height: 34,
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFEF2F2),
                                              borderRadius: BorderRadius.circular(8),
                                            ),
                                            child: const Icon(
                                              Icons.picture_as_pdf_rounded,
                                              color: Color(0xFFEF4444),
                                              size: 18,
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  item.dateRangeLabel,
                                                  style: GoogleFonts.inter(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppConstants.posTextDark,
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  'Generated: ${item.generatedAtLabel}',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 11.5,
                                                    fontWeight: FontWeight.w500,
                                                    color: AppConstants.posGreenDark,
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  item.fileName,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: GoogleFonts.inter(
                                                    fontSize: 11,
                                                    color: AppConstants.posTextLight,
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 6,
                                            children: [
                                              if (readyEntry != null &&
                                                  widget.onPreviewJsonReport != null)
                                                OutlinedButton(
                                                  key: Key(
                                                    'saved_pdf_data_${type.apiValue}_$idx',
                                                  ),
                                                  onPressed: () {
                                                    Navigator.of(context).pop();
                                                    widget.onPreviewJsonReport!(
                                                      readyEntry,
                                                    );
                                                  },
                                                  style: OutlinedButton.styleFrom(
                                                    foregroundColor:
                                                        AppConstants.posGreenDark,
                                                    side: const BorderSide(
                                                      color: AppConstants
                                                          .posGreenBorder,
                                                    ),
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                      horizontal: 10,
                                                      vertical: 8,
                                                    ),
                                                  ),
                                                  child: const Text('View Data'),
                                                ),
                                              ElevatedButton.icon(
                                                key: Key(
                                                  'saved_pdf_open_${type.apiValue}_$idx',
                                                ),
                                                onPressed: () => _openPdf(item),
                                                icon: const Icon(
                                                  Icons.open_in_new_rounded,
                                                  size: 14,
                                                ),
                                                label: const Text('Open PDF'),
                                                style: ElevatedButton.styleFrom(
                                                  backgroundColor:
                                                      AppConstants.posGreen,
                                                  foregroundColor: Colors.white,
                                                  elevation: 0,
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 8,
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
                              }),
                            ),
                        ],
                      ),
                    );
                  }),
                  ),
                ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

