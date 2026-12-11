import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/report_file_item.dart';
import '../utils/api_error_helper.dart';
import '../widgets/report_top_notification.dart';
import 'analytics_service.dart';
import 'report_storage_service.dart';

/// Application-wide singleton service managing background report generation,
/// status polling, disk saving, and global notification display across all POS pages.
class ReportGenerationService extends ChangeNotifier {
  ReportGenerationService._();
  static final ReportGenerationService instance = ReportGenerationService._();

  String? _activeJobId;
  String _status = 'IDLE'; // IDLE, PENDING, PROCESSING, COMPLETED, FAILED
  int _progress = 0;
  DateTime? _startDate;
  DateTime? _endDate;
  bool _isSaving = false;
  ReportFileItem? _latestSavedReport;
  String? _errorMessage;
  Timer? _pollTimer;

  // ── Public Getters ──────────────────────────────────────────────────
  String? get activeJobId => _activeJobId;
  String get status => _status;
  int get progress => _progress;
  DateTime? get startDate => _startDate;
  DateTime? get endDate => _endDate;
  bool get isSaving => _isSaving;
  ReportFileItem? get latestSavedReport => _latestSavedReport;
  String? get errorMessage => _errorMessage;

  bool get isBusy =>
      _status == 'PENDING' || _status == 'PROCESSING' || _isSaving;

  String get displayProgressText {
    if (_isSaving) return 'Saving Report...';
    if (_status == 'PENDING' || _status == 'PROCESSING') {
      return _progress > 0 ? 'Generating... $_progress%' : 'Generating...';
    }
    return 'Generate Report';
  }

  // ── API Formatting Helper ───────────────────────────────────────────
  String _formatDateForApi(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  // ── Start Report Generation ─────────────────────────────────────────
  Future<bool> startReportGeneration({
    required DateTime startDate,
    required DateTime endDate,
  }) async {
    if (isBusy) return false;

    _startDate = startDate;
    _endDate = endDate;
    _activeJobId = null;
    _status = 'PENDING';
    _progress = 0;
    _errorMessage = null;
    _latestSavedReport = null;
    notifyListeners();

    final sStr = _formatDateForApi(startDate);
    final eStr = _formatDateForApi(endDate);

    try {
      final res = await AnalyticsService.instance.createReportJob(
        startDate: sStr,
        endDate: eStr,
      );

      if (res['success'] == true && res['job_id'] != null) {
        _activeJobId = res['job_id'] as String;
        _startPolling();
        notifyListeners();
        return true;
      } else {
        _status = 'FAILED';
        _errorMessage = ApiErrorHelper.sanitizeFailureMessage(
          res['message']?.toString(),
        );
        notifyListeners();
        return false;
      }
    } catch (_) {
      _status = 'FAILED';
      _errorMessage = ApiErrorHelper.standardErrorMessage;
      notifyListeners();
      return false;
    }
  }

  // ── Resume Active Job on Screen/App Load ────────────────────────────
  Future<void> checkAndResumeActiveJob() async {
    if (isBusy) return;

    try {
      final res = await AnalyticsService.instance.getLatestReportJob();
      if (res['success'] != true || res['job'] == null) return;

      final job = res['job'] as Map<String, dynamic>;
      final jobStatus = job['status'] as String? ?? '';
      final jobId = job['job_id'] as String?;

      if (jobId != null && (jobStatus == 'PENDING' || jobStatus == 'PROCESSING')) {
        _activeJobId = jobId;
        _status = jobStatus;
        _progress = (job['progress'] as num?)?.toInt() ?? 0;
        _startPolling();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('Error checking latest report job: $e');
    }
  }

  // ── Background Polling ──────────────────────────────────────────────
  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _pollJobStatus(),
    );
  }

  Future<void> _pollJobStatus() async {
    if (_activeJobId == null) {
      _pollTimer?.cancel();
      _pollTimer = null;
      return;
    }

    try {
      final res = await AnalyticsService.instance.getReportJobStatus(_activeJobId!);
      if (res['success'] == true && res['job'] != null) {
        final job = res['job'] as Map<String, dynamic>;
        final jobStatus = job['status'] as String? ?? '';
        final jobProgress = (job['progress'] as num?)?.toInt() ?? 0;

        _status = jobStatus;
        _progress = jobProgress;
        notifyListeners();

        if (jobStatus == 'COMPLETED') {
          _pollTimer?.cancel();
          _pollTimer = null;
          await _handleCompletedJob(job);
        } else if (jobStatus == 'FAILED') {
          _pollTimer?.cancel();
          _pollTimer = null;
          _status = 'FAILED';
          _errorMessage = ApiErrorHelper.sanitizeFailureMessage(
            job['error_message']?.toString(),
          );
          _activeJobId = null;
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('Error polling report job status: $e');
    }
  }

  // ── Save Completed PDF and Show Global Notification ─────────────────
  Future<void> _handleCompletedJob(Map<String, dynamic> job) async {
    _isSaving = true;
    notifyListeners();

    try {
      final serverFilePath = job['file_path'] as String?;
      final reportsDir = await ReportStorageService.instance.getReportsDirectory();
      String savedPath;
      String savedFileName;

      final start = _startDate ?? DateTime.now();
      final end = _endDate ?? DateTime.now();

      if (serverFilePath != null && File(serverFilePath).existsSync()) {
        final serverFile = File(serverFilePath);
        // If server saved it directly inside reportsDir, reuse it directly
        if (p.normalize(p.dirname(serverFilePath)).toLowerCase() ==
            p.normalize(reportsDir.path).toLowerCase()) {
          savedPath = serverFilePath;
          savedFileName = p.basename(serverFilePath);
        } else {
          // Copy/write to user's reportsDir
          final bytes = await serverFile.readAsBytes();
          final dynamicFileName =
              ReportStorageService.instance.generateAnalyticsReportFileName(
            startDate: start,
            endDate: end,
          );
          final saved = await ReportStorageService.instance.saveReportBytes(
            bytes: bytes,
            fileName: dynamicFileName,
          );
          savedPath = saved.path;
          savedFileName = saved.name;
        }
      } else if (_activeJobId != null) {
        final bytes =
            await AnalyticsService.instance.downloadReportPdfBytes(_activeJobId!);
        if (bytes == null || bytes.isEmpty) {
          _errorMessage = ApiErrorHelper.standardErrorMessage;
          _status = 'FAILED';
          return;
        }

        final dynamicFileName =
            ReportStorageService.instance.generateAnalyticsReportFileName(
          startDate: start,
          endDate: end,
        );

        final saved = await ReportStorageService.instance.saveReportBytes(
          bytes: Uint8List.fromList(bytes),
          fileName: dynamicFileName,
        );
        savedPath = saved.path;
        savedFileName = saved.name;
      } else {
        _errorMessage = ApiErrorHelper.standardErrorMessage;
        _status = 'FAILED';
        return;
      }

      final stat = await File(savedPath).stat();
      _latestSavedReport = ReportFileItem(
        name: savedFileName,
        path: savedPath,
        sizeBytes: stat.size,
        modified: stat.modified,
        extension: p.extension(savedFileName).replaceAll('.', ''),
      );

      // Trigger the neat top notification banner across any active page
      ReportTopNotification.show(
        fileName: savedFileName,
        filePath: savedPath,
      );
    } catch (e) {
      _errorMessage = ApiErrorHelper.standardErrorMessage;
      _status = 'FAILED';
      debugPrint('Error saving report in background: $e');
    } finally {
      _isSaving = false;
      _status = 'IDLE';
      _progress = 0;
      _activeJobId = null;
      notifyListeners();
    }
  }

  void cancel() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _status = 'IDLE';
    _progress = 0;
    _activeJobId = null;
    _isSaving = false;
    notifyListeners();
  }
}
