import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constants/app_constants.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'report_service.dart';
import 'today_report_storage.dart';

/// Explicit lifecycle states for POS Frontend background report generation.
enum TodayReportBgStatus {
  idle,
  generating,
  completed,
  failed,
}

/// Per-report + date-range background generation state.
class BgReportEntry {
  BgReportEntry({
    required this.key,
    required this.reportType,
    required this.startDate,
    required this.endDate,
    required this.start,
    required this.end,
    this.status = TodayReportBgStatus.idle,
    this.jobId,
    this.progress = 0,
    this.errorMessage,
    this.downloadFailed = false,
    this.completedReport,
    this.tempJsonDeleted = false,
  }) : updatedAt = DateTime.now();

  final String key;
  final PosReportType reportType;
  final String startDate;
  final String endDate;
  final DateTime start;
  final DateTime end;

  TodayReportBgStatus status;
  int? jobId;
  int progress;
  String? errorMessage;
  bool downloadFailed;
  SavedTodayReportData? completedReport;
  bool tempJsonDeleted;
  DateTime updatedAt;

  bool isFinalizing = false;
  bool isPolling = false;

  bool get isGenerating => status == TodayReportBgStatus.generating;

  /// Ready to open via **View Report** while its temporary `.json` file exists
  /// in `IQ POS/DataJson/`.
  bool get isReadyForView =>
      status == TodayReportBgStatus.completed &&
      completedReport != null &&
      !tempJsonDeleted;
}

/// Unified application-wide service driving server-side (>10 days) background
/// generation for Today's, Product, Category, and Hourly reports.
///
/// Uses a single shared Sidequest queue (`/api/reports/today/*`) and shared poll
/// timer, stores PDFs permanently in `IQ POS/Today's Reports/` and temporary
/// per-report JSON files in `IQ POS/DataJson/` until viewed.
class TodayReportBackgroundService extends ChangeNotifier {
  TodayReportBackgroundService._();
  static final TodayReportBackgroundService instance =
      TodayReportBackgroundService._();

  @visibleForTesting
  http.Client client = http.Client();

  @visibleForTesting
  Duration pollInterval = const Duration(seconds: 2);

  final Map<String, BgReportEntry> _entries = <String, BgReportEntry>{};
  final Map<PosReportType, ({DateTime start, DateTime end})>
      _selectedRangeByType = <PosReportType, ({DateTime start, DateTime end})>{};
  final Map<PosReportType, String> _focusedKeyByType =
      <PosReportType, String>{};
  final Set<int> _downloadedJobIds = <int>{};

  String? _focusedKey;
  SavedTodayReportData? _bannerReport;
  SavedTodayReportData? _pendingViewReport;
  bool _showNotificationBanner = false;
  bool _viewedFromNotification = false;
  Timer? _pollTimer;
  bool _isPollTickInFlight = false;
  Future<void>? _activePollFuture;

  /// Canonical key per `(reportType, startDate, endDate)`.
  static String entryKey(
    PosReportType reportType,
    String startDate,
    String endDate,
  ) {
    return '${reportType.apiValue}|$startDate|$endDate';
  }

  /// Returns inclusive calendar day count using UTC dates so DST transitions
  /// never skew range checks.
  static int countInclusiveDays(DateTime start, DateTime end) {
    final s = DateTime.utc(start.year, start.month, start.day);
    final e = DateTime.utc(end.year, end.month, end.day);
    if (e.isBefore(s)) return 0;
    return e.difference(s).inDays + 1;
  }

  BgReportEntry? get _focusedEntry {
    if (_focusedKey != null && _entries.containsKey(_focusedKey)) {
      return _entries[_focusedKey];
    }
    if (_entries.isNotEmpty) {
      return _entries.values.last;
    }
    return null;
  }

  TodayReportBgStatus get status =>
      _focusedEntry?.status ?? TodayReportBgStatus.idle;
  int? get activeJobId => _focusedEntry?.jobId;
  int get progress => _focusedEntry?.progress ?? 0;
  DateTime? get startDate => _focusedEntry?.start;
  DateTime? get endDate => _focusedEntry?.end;
  SavedTodayReportData? get completedReport => _focusedEntry?.completedReport;
  SavedTodayReportData? get bannerReport => _bannerReport;
  SavedTodayReportData? get pendingViewReport => _pendingViewReport;
  bool get showNotificationBanner =>
      _showNotificationBanner && _bannerReport != null;
  bool get viewedFromNotification => _viewedFromNotification;
  String? get errorMessage => _focusedEntry?.errorMessage;

  bool get isGenerating => _entries.values.any((e) => e.isGenerating);
  bool get hasCompletedReport =>
      _focusedEntry?.status == TodayReportBgStatus.completed &&
      _focusedEntry?.completedReport != null;

  List<BgReportEntry> get entries => List.unmodifiable(_entries.values);

  List<BgReportEntry> get generatingEntries =>
      _entries.values.where((e) => e.isGenerating).toList(growable: false);

  List<BgReportEntry> get readyEntries {
    final list = _entries.values
        .where((e) => e.isReadyForView)
        .toList(growable: false);
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  List<SavedTodayReportData> get readyReports =>
      readyEntries.map((e) => e.completedReport!).toList(growable: false);

  ({DateTime start, DateTime end})? selectedRangeFor(PosReportType type) =>
      _selectedRangeByType[type];

  void setSelectedRange(PosReportType type, DateTime start, DateTime end) {
    final s = DateTime(start.year, start.month, start.day);
    final e = DateTime(end.year, end.month, end.day);
    _selectedRangeByType[type] = (start: s, end: e);
    final key = entryKey(
      type,
      ReportService.formatLocalDate(s),
      ReportService.formatLocalDate(e),
    );
    _focusedKey = key;
    _focusedKeyByType[type] = key;
  }

  BgReportEntry? entryFor(
    PosReportType type,
    DateTime start,
    DateTime end,
  ) {
    final key = entryKey(
      type,
      ReportService.formatLocalDate(start),
      ReportService.formatLocalDate(end),
    );
    return _entries[key];
  }

  BgReportEntry? entryForKey(String key) => _entries[key];

  List<BgReportEntry> entriesForType(PosReportType type) {
    final list = _entries.values
        .where((e) => e.reportType == type)
        .toList(growable: false);
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  BgReportEntry? focusedEntryForType(
    PosReportType type, {
    DateTime? start,
    DateTime? end,
  }) {
    if (start != null && end != null) {
      final exact = entryFor(type, start, end);
      if (exact != null) return exact;
    }
    final typeKey = _focusedKeyByType[type];
    if (typeKey != null && _entries.containsKey(typeKey)) {
      return _entries[typeKey];
    }
    final list = entriesForType(type);
    return list.isNotEmpty ? list.first : null;
  }

  bool isGeneratingType(PosReportType type) =>
      _entries.values.any((e) => e.reportType == type && e.isGenerating);

  bool hasReadyForType(PosReportType type) =>
      _entries.values.any((e) => e.reportType == type && e.isReadyForView);

  void focusType(PosReportType type, {DateTime? start, DateTime? end}) {
    if (start != null && end != null) {
      setSelectedRange(type, start, end);
      return;
    }
    final existing = focusedEntryForType(type);
    if (existing != null) {
      _focusedKey = existing.key;
      _focusedKeyByType[type] = existing.key;
    }
  }

  /// Starts a background generation job on the backend for any supported report
  /// type when the selected range exceeds 10 inclusive days.
  Future<bool> startGeneration({
    PosReportType reportType = PosReportType.today,
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    final days = countInclusiveDays(startDate, endDate);
    if (days <= 10) return false;

    final start = DateTime(startDate.year, startDate.month, startDate.day);
    final end = DateTime(endDate.year, endDate.month, endDate.day);
    final startStr = ReportService.formatLocalDate(start);
    final endStr = ReportService.formatLocalDate(end);
    final key = entryKey(reportType, startStr, endStr);

    _selectedRangeByType[reportType] = (start: start, end: end);
    _focusedKey = key;
    _focusedKeyByType[reportType] = key;

    final existing = _entries[key];
    if (existing != null && existing.isGenerating) {
      return false;
    }

    if (AppModeController.instance.isOfflineMode) {
      return false;
    }

    final entry = BgReportEntry(
      key: key,
      reportType: reportType,
      startDate: startStr,
      endDate: endStr,
      start: start,
      end: end,
      status: TodayReportBgStatus.generating,
      progress: 0,
    );
    _entries[key] = entry;
    notifyListeners();

    try {
      final headers = await AuthService.instance.getAuthHeaders(isJson: true);
      final bizId = await AuthService.instance.getBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final uri =
          Uri.parse('${AppConstants.baseUrl}/api/reports/today/generate');
      final res = await client
          .post(
            uri,
            headers: headers,
            body: jsonEncode({
              if (bizId != null && bizId.isNotEmpty) 'business_id': bizId,
              if (locId != null && locId > 0) 'location_id': locId,
              'startDate': startStr,
              'endDate': endStr,
              'report_type': reportType.apiValue,
              'filters': const <String, dynamic>{},
            }),
          )
          .timeout(const Duration(seconds: 15));

      final decoded = ApiErrorHelper.fromHttpResponse(res);
      if (res.statusCode < 200 ||
          res.statusCode >= 300 ||
          decoded['success'] != true ||
          decoded['job'] is! Map) {
        _markEntryFailed(
          entry,
          decoded['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
        );
        return false;
      }

      final job = Map<String, dynamic>.from(decoded['job'] as Map);
      final jobId = AppConstants.parseInt(job['id']);
      if (jobId <= 0) {
        _markEntryFailed(entry, ApiErrorHelper.standardErrorMessage);
        return false;
      }

      entry.jobId = jobId;
      entry.progress = AppConstants.parseInt(job['progress']).clamp(0, 100);
      entry.updatedAt = DateTime.now();
      final jobStatus = (job['status']?.toString() ?? '').toLowerCase();

      if (jobStatus == 'completed') {
        final reusable = await _findReusableLocalEntryForJob(jobId);
        if (reusable != null && reusable.completedReport != null) {
          entry.completedReport = reusable.completedReport;
          entry.status = TodayReportBgStatus.completed;
          entry.progress = 100;
          entry.downloadFailed = false;
          entry.tempJsonDeleted = false;
          _bannerReport = entry.completedReport;
          _showNotificationBanner = true;
          notifyListeners();
          return true;
        }
        // User explicitly generated this report and no unviewed JSON is stored locally.
        _downloadedJobIds.remove(jobId);
        await _finalizeCompletedJob(entry, jobId);
      } else if (jobStatus == 'failed') {
        _markEntryFailed(
          entry,
          job['error_message']?.toString() ??
              ApiErrorHelper.standardErrorMessage,
        );
        return false;
      } else {
        _ensurePolling();
        notifyListeners();
      }
      return true;
    } catch (e) {
      final err = ApiErrorHelper.fromException(e);
      _markEntryFailed(
        entry,
        err['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
      );
      return false;
    }
  }

  /// Retries a failed report entry:
  /// - If the backend job completed (`jobId != null` & `downloadFailed == true`),
  ///   retries local PDF + JSON download directly without re-running the job.
  /// - Otherwise hits `/api/reports/today/generated/:id/retry` or starts a new job.
  Future<bool> retryEntry(String key) async {
    final entry = _entries[key];
    if (entry == null) return false;
    if (entry.isGenerating) return false;

    _focusedKey = key;
    _focusedKeyByType[entry.reportType] = key;

    if (entry.downloadFailed && entry.jobId != null) {
      final jobId = entry.jobId!;
      _downloadedJobIds.remove(jobId);
      entry.status = TodayReportBgStatus.generating;
      entry.progress = 95;
      entry.errorMessage = null;
      entry.downloadFailed = false;
      entry.updatedAt = DateTime.now();
      notifyListeners();
      await _finalizeCompletedJob(entry, jobId);
      return entry.status == TodayReportBgStatus.completed;
    }

    if (entry.jobId != null) {
      final jobId = entry.jobId!;
      entry.status = TodayReportBgStatus.generating;
      entry.progress = 0;
      entry.errorMessage = null;
      entry.downloadFailed = false;
      entry.updatedAt = DateTime.now();
      notifyListeners();

      try {
        final headers = await AuthService.instance.getAuthHeaders(isJson: true);
        final bizId = await AuthService.instance.getBusinessId();
        final locId = await AuthService.instance.getLocationId();
        final uri = Uri.parse(
          '${AppConstants.baseUrl}/api/reports/today/generated/$jobId/retry',
        );
        final res = await client
            .post(
              uri,
              headers: headers,
              body: jsonEncode({
                if (bizId != null && bizId.isNotEmpty) 'business_id': bizId,
                if (locId != null && locId > 0) 'location_id': locId,
              }),
            )
            .timeout(const Duration(seconds: 15));

        final decoded = ApiErrorHelper.fromHttpResponse(res);
        if (res.statusCode >= 200 &&
            res.statusCode < 300 &&
            decoded['success'] == true &&
            decoded['job'] is Map) {
          final job = Map<String, dynamic>.from(decoded['job'] as Map);
          final nextJobId = AppConstants.parseInt(job['id']);
          if (nextJobId > 0) {
            entry.jobId = nextJobId;
            _ensurePolling();
            notifyListeners();
            return true;
          }
        }
      } catch (_) {
        // Fall through to full regeneration.
      }
    }

    return startGeneration(
      reportType: entry.reportType,
      startDate: entry.start,
      endDate: entry.end,
    );
  }

  void _ensurePolling() {
    if (_pollTimer != null && _pollTimer!.isActive) return;
    _pollTimer = Timer.periodic(pollInterval, (_) {
      unawaited(pollStatusOnce());
    });
  }

  void _stopPollingIfIdle() {
    final stillActive = _entries.values.any(
      (e) => e.status == TodayReportBgStatus.generating && e.jobId != null,
    );
    if (!stillActive) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  /// Polls all currently generating backend jobs once. Exposed for deterministic
  /// tests.
  @visibleForTesting
  Future<void> pollStatusOnce() async {
    if (_isPollTickInFlight && _activePollFuture != null) {
      return _activePollFuture;
    }

    final future = _runPollTick();
    _activePollFuture = future;
    return future;
  }

  Future<void> _runPollTick() async {
    if (AppModeController.instance.isOfflineMode) {
      _stopPollingIfIdle();
      return;
    }
    _isPollTickInFlight = true;
    try {
      final active = _entries.values
          .where(
            (e) =>
                e.status == TodayReportBgStatus.generating &&
                e.jobId != null &&
                !e.isFinalizing &&
                !e.isPolling,
          )
          .toList(growable: false);

      if (active.isEmpty) {
        _stopPollingIfIdle();
        return;
      }

      await Future.wait(active.map(_pollSingleEntry));
      _stopPollingIfIdle();
    } finally {
      _isPollTickInFlight = false;
      _activePollFuture = null;
    }
  }

  Future<void> _pollSingleEntry(BgReportEntry entry) async {
    final jobId = entry.jobId;
    if (jobId == null ||
        entry.status != TodayReportBgStatus.generating ||
        entry.isFinalizing ||
        entry.isPolling) {
      return;
    }

    entry.isPolling = true;
    try {
      final headers = await AuthService.instance.getAuthHeaders();
      final bizId = await AuthService.instance.getBusinessId();
      final uri = Uri.parse(
        '${AppConstants.baseUrl}/api/reports/today/generated/$jobId',
      ).replace(
        queryParameters: (bizId != null && bizId.isNotEmpty)
            ? {'business_id': bizId}
            : null,
      );

      final res = await client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 15));

      if (entry.status != TodayReportBgStatus.generating ||
          entry.jobId != jobId) {
        return;
      }

      final decoded = ApiErrorHelper.fromHttpResponse(res);
      if (res.statusCode < 200 ||
          res.statusCode >= 300 ||
          decoded['success'] != true ||
          decoded['job'] is! Map) {
        if (res.statusCode == 401 ||
            res.statusCode == 403 ||
            res.statusCode == 404) {
          _markEntryFailed(
            entry,
            decoded['message']?.toString() ??
                ApiErrorHelper.standardErrorMessage,
          );
        }
        return;
      }

      final job = Map<String, dynamic>.from(decoded['job'] as Map);
      final jobStatus = (job['status']?.toString() ?? '').toLowerCase();
      entry.progress = AppConstants.parseInt(job['progress']).clamp(0, 100);
      entry.updatedAt = DateTime.now();

      if (jobStatus == 'completed') {
        await _finalizeCompletedJob(entry, jobId);
      } else if (jobStatus == 'failed') {
        _markEntryFailed(
          entry,
          job['error_message']?.toString() ??
              ApiErrorHelper.standardErrorMessage,
        );
      } else {
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[TodayReportBg] pollStatusOnce warning: $e');
    } finally {
      entry.isPolling = false;
    }
  }

  Future<BgReportEntry?> _findReusableLocalEntryForJob(int jobId) async {
    for (final existing in _entries.values) {
      if (existing.jobId == jobId &&
          existing.completedReport != null &&
          !existing.tempJsonDeleted) {
        final jsonExists =
            await File(existing.completedReport!.jsonPath).exists();
        final pdfExists =
            await File(existing.completedReport!.pdfPath).exists();
        if (jsonExists && pdfExists) {
          return existing;
        }
      }
    }
    return null;
  }

  Future<void> _finalizeCompletedJob(BgReportEntry entry, int jobId) async {
    if (entry.isFinalizing) return;

    // Prevent repeated downloads if this jobId has already been finalized locally.
    if (_downloadedJobIds.contains(jobId)) {
      final reusable = await _findReusableLocalEntryForJob(jobId);
      if (reusable != null && reusable.completedReport != null) {
        entry.completedReport = reusable.completedReport;
        entry.status = TodayReportBgStatus.completed;
        entry.progress = 100;
        entry.downloadFailed = false;
        entry.tempJsonDeleted = false;
        entry.updatedAt = DateTime.now();
        _bannerReport = entry.completedReport;
        _showNotificationBanner = true;
        notifyListeners();
        return;
      }
    }

    entry.isFinalizing = true;
    try {
      final headers = await AuthService.instance.getAuthHeaders();
      final bizId = await AuthService.instance.getBusinessId();
      final qp = (bizId != null && bizId.isNotEmpty)
          ? {'business_id': bizId}
          : null;

      final downloadUri = Uri.parse(
        '${AppConstants.baseUrl}/api/reports/today/generated/$jobId/download',
      ).replace(queryParameters: qp);
      final dataUri = Uri.parse(
        '${AppConstants.baseUrl}/api/reports/today/generated/$jobId/data',
      ).replace(queryParameters: qp);

      final responses = await Future.wait([
        client
            .get(downloadUri, headers: headers)
            .timeout(const Duration(seconds: 60)),
        client
            .get(dataUri, headers: headers)
            .timeout(const Duration(seconds: 30)),
      ]);

      if (entry.status != TodayReportBgStatus.generating ||
          entry.jobId != jobId) {
        return;
      }

      final pdfRes = responses[0];
      final dataRes = responses[1];

      if (pdfRes.statusCode < 200 ||
          pdfRes.statusCode >= 300 ||
          pdfRes.bodyBytes.isEmpty) {
        _markEntryFailed(
          entry,
          ApiErrorHelper.standardErrorMessage,
          downloadFailed: true,
        );
        return;
      }

      final dataDecoded = ApiErrorHelper.fromHttpResponse(dataRes);
      final innerData = dataDecoded['data'];
      final rawSummary = innerData is Map ? innerData['summary'] : null;
      if (dataRes.statusCode < 200 ||
          dataRes.statusCode >= 300 ||
          dataDecoded['success'] != true ||
          innerData is! Map ||
          rawSummary is! Map) {
        _markEntryFailed(
          entry,
          dataDecoded['message']?.toString() ??
              ApiErrorHelper.standardErrorMessage,
          downloadFailed: true,
        );
        return;
      }

      final resolvedType = PosReportType.fromApiValue(
        dataDecoded['report_type']?.toString() ?? entry.reportType.apiValue,
      );
      final startStr =
          dataDecoded['start_date']?.toString().trim().isNotEmpty == true
              ? dataDecoded['start_date'].toString().trim()
              : entry.startDate;
      final endStr =
          dataDecoded['end_date']?.toString().trim().isNotEmpty == true
              ? dataDecoded['end_date'].toString().trim()
              : entry.endDate;

      final saved = await TodayReportStorage.instance.saveGeneratedReport(
        reportType: resolvedType,
        jobId: jobId,
        startDate: startStr,
        endDate: endStr,
        pdfBytes: Uint8List.fromList(pdfRes.bodyBytes),
        data: Map<String, dynamic>.from(innerData),
      );

      if (entry.status != TodayReportBgStatus.generating ||
          entry.jobId != jobId) {
        return;
      }

      _downloadedJobIds.add(jobId);
      entry.completedReport = saved;
      entry.status = TodayReportBgStatus.completed;
      entry.progress = 100;
      entry.errorMessage = null;
      entry.downloadFailed = false;
      entry.tempJsonDeleted = false;
      entry.updatedAt = DateTime.now();

      _bannerReport = saved;
      _showNotificationBanner = true;
      _viewedFromNotification = false;
      notifyListeners();
    } catch (_) {
      if (entry.status == TodayReportBgStatus.generating &&
          entry.jobId == jobId) {
        _markEntryFailed(
          entry,
          ApiErrorHelper.standardErrorMessage,
          downloadFailed: true,
        );
      }
    } finally {
      entry.isFinalizing = false;
    }
  }

  /// Restores any pending unviewed `.json` report files currently present in
  /// `IQ POS/DataJson/` (for example after reopening the app or Reports screen).
  Future<void> restorePendingFromDisk() async {
    List<SavedTodayReportData> pending = const [];
    try {
      pending = await TodayReportStorage.instance.listPendingJsonReports();
    } catch (_) {
      return;
    }
    if (pending.isEmpty) return;

    var changed = false;
    for (final saved in pending) {
      final key = entryKey(saved.reportType, saved.startDate, saved.endDate);
      final existing = _entries[key];
      if (existing != null &&
          existing.isGenerating) {
        continue;
      }
      if (existing != null &&
          existing.completedReport?.jsonPath == saved.jsonPath &&
          !existing.tempJsonDeleted) {
        continue;
      }

      final start = DateTime.tryParse(saved.startDate) ?? DateTime.now();
      final end = DateTime.tryParse(saved.endDate) ?? start;
      final restored = BgReportEntry(
        key: key,
        reportType: saved.reportType,
        startDate: saved.startDate,
        endDate: saved.endDate,
        start: DateTime(start.year, start.month, start.day),
        end: DateTime(end.year, end.month, end.day),
        status: TodayReportBgStatus.completed,
        jobId: saved.jobId > 0 ? saved.jobId : null,
        progress: 100,
        completedReport: saved,
        tempJsonDeleted: false,
      );
      if (saved.jobId > 0) {
        _downloadedJobIds.add(saved.jobId);
      }
      _entries[key] = restored;
      changed = true;
    }

    if (changed) {
      notifyListeners();
    }
  }

  /// Reads the banner report's `.json` from `IQ POS/DataJson/` and stages it
  /// as [_pendingViewReport] so `ReportsScreen` renders it and deletes ONLY that
  /// `.json` file once displayed.
  Future<SavedTodayReportData?> openBannerReportForView() async {
    final target = _bannerReport ??
        (readyReports.isNotEmpty ? readyReports.first : null);
    if (target == null) {
      _showNotificationBanner = false;
      notifyListeners();
      return null;
    }

    final key = entryKey(target.reportType, target.startDate, target.endDate);
    final loaded = await prepareReportForViewing(key, fallback: target);
    _showNotificationBanner = false;
    if (loaded != null) {
      _pendingViewReport = loaded;
      _viewedFromNotification = true;
      _selectedRangeByType[loaded.reportType] = (
        start: DateTime.tryParse(loaded.startDate) ?? DateTime.now(),
        end: DateTime.tryParse(loaded.endDate) ?? DateTime.now(),
      );
      _focusedKey = key;
      _focusedKeyByType[loaded.reportType] = key;
    }
    notifyListeners();
    return loaded;
  }

  /// Reads the corresponding `.json` file from `IQ POS/DataJson/` without
  /// hitting the backend and without deleting the `.json` until rendering
  /// completes.
  Future<SavedTodayReportData?> prepareReportForViewing(
    String key, {
    SavedTodayReportData? fallback,
  }) async {
    final entry = _entries[key];
    final jsonPath = entry?.completedReport?.jsonPath ?? fallback?.jsonPath;
    if (jsonPath == null || jsonPath.isEmpty) {
      return null;
    }

    final loaded = await TodayReportStorage.instance.readReportData(jsonPath);
    if (loaded == null) {
      if (entry != null) {
        entry.tempJsonDeleted = true;
        entry.updatedAt = DateTime.now();
        notifyListeners();
      }
      return null;
    }

    if (entry != null) {
      entry.completedReport = loaded;
      entry.tempJsonDeleted = false;
      _focusedKey = key;
      _focusedKeyByType[loaded.reportType] = key;
      _selectedRangeByType[loaded.reportType] = (
        start: entry.start,
        end: entry.end,
      );
    }
    return loaded;
  }

  /// Backward-compatible wrapper that opens the banner report (or focused
  /// ready report) for viewing.
  Future<SavedTodayReportData?> loadLocallyStoredReportForView() {
    return openBannerReportForView();
  }

  /// Called **after** the report UI has successfully rendered [report].
  /// Deletes ONLY [report.jsonPath] from `IQ POS/DataJson/`, keeping all other
  /// reports' `.json` files and ALL saved PDF files in `IQ POS/Today's Reports/`.
  Future<bool> markReportViewedAndDeleteTempJson(
    SavedTodayReportData report,
  ) async {
    final deleted =
        await TodayReportStorage.instance.deleteTempJsonFile(report.jsonPath);

    final key = entryKey(report.reportType, report.startDate, report.endDate);
    final entry = _entries[key];
    if (entry != null) {
      entry.tempJsonDeleted = true;
      entry.updatedAt = DateTime.now();
    }

    if (_bannerReport?.jsonPath == report.jsonPath) {
      _bannerReport = null;
      _showNotificationBanner = false;
    }
    if (_pendingViewReport?.jsonPath == report.jsonPath) {
      _pendingViewReport = null;
    }
    notifyListeners();
    return deleted;
  }

  /// Navigating between POS screens must keep active background jobs AND any
  /// unviewed reports in `IQ POS/DataJson/` intact.
  Future<void> clearAfterViewing() async {
    _viewedFromNotification = false;
    _pendingViewReport = null;
    notifyListeners();
  }

  /// Dismisses the floating completion notification banner without deleting
  /// unviewed report `.json` files needed by **View Report** on ReportsScreen.
  Future<void> dismissNotificationAndClear() async {
    _viewedFromNotification = false;
    _showNotificationBanner = false;
    _bannerReport = null;
    notifyListeners();
  }

  void _markEntryFailed(
    BgReportEntry entry,
    String message, {
    bool downloadFailed = false,
  }) {
    if (!downloadFailed) {
      entry.jobId = null;
    }
    entry.downloadFailed = downloadFailed;
    entry.progress = 0;
    entry.status = TodayReportBgStatus.failed;
    entry.errorMessage = ApiErrorHelper.sanitizeFailureMessage(message);
    entry.updatedAt = DateTime.now();
    _stopPollingIfIdle();
    notifyListeners();
  }

  /// Stops timers and resets in-memory state cleanly (e.g. on sign-out or tests).
  void reset({bool notify = true}) {
    _pollTimer?.cancel();
    _pollTimer = null;
    _entries.clear();
    _selectedRangeByType.clear();
    _focusedKeyByType.clear();
    _downloadedJobIds.clear();
    _focusedKey = null;
    _bannerReport = null;
    _pendingViewReport = null;
    _showNotificationBanner = false;
    _viewedFromNotification = false;
    _isPollTickInFlight = false;
    _activePollFuture = null;
    if (notify) {
      notifyListeners();
    }
  }
}
