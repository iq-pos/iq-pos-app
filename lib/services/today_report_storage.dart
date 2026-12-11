import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'export_storage.dart';

/// Unified report types supported by POS background report generation and local storage.
enum PosReportType {
  today,
  products,
  category,
  hourly;

  String get apiValue => switch (this) {
        PosReportType.today => 'today',
        PosReportType.products => 'products',
        PosReportType.category => 'category',
        PosReportType.hourly => 'hourly',
      };

  String get displayName => switch (this) {
        PosReportType.today => "Today's Report",
        PosReportType.products => 'Product Report',
        PosReportType.category => 'Category Report',
        PosReportType.hourly => 'Hourly Report',
      };

  String get filePrefix => switch (this) {
        PosReportType.today => 'Todays_Report',
        PosReportType.products => 'Product_Report',
        PosReportType.category => 'Category_Report',
        PosReportType.hourly => 'Hourly_Report',
      };

  static PosReportType fromApiValue(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'product':
      case 'products':
        return PosReportType.products;
      case 'category':
      case 'categories':
        return PosReportType.category;
      case 'hourly':
      case 'hours':
        return PosReportType.hourly;
      case 'today':
      case 'todays':
      case 'today_report':
      default:
        return PosReportType.today;
    }
  }
}

/// Locally persisted background-generated report payload (JSON in `IQ POS/DataJson/`)
/// and permanent timestamped PDF (`IQ POS/Reports/`).
class SavedTodayReportData {
  final PosReportType reportType;
  final int jobId;
  final String startDate;
  final String endDate;
  final DateTime generatedAt;
  final String pdfPath;
  final String pdfFileName;
  final String jsonPath;
  final String jsonFileName;
  final Map<String, dynamic> data;

  SavedTodayReportData({
    this.reportType = PosReportType.today,
    required this.jobId,
    required this.startDate,
    required this.endDate,
    required this.generatedAt,
    required this.pdfPath,
    required this.pdfFileName,
    this.jsonPath = '',
    this.jsonFileName = '',
    Map<String, dynamic>? data,
    Map<String, dynamic>? summary,
  }) : data = _normalizeDataMap(data: data, summary: summary);

  static Map<String, dynamic> _normalizeDataMap({
    Map<String, dynamic>? data,
    Map<String, dynamic>? summary,
  }) {
    if (data != null && data.isNotEmpty) {
      return Map<String, dynamic>.from(data);
    }
    if (summary != null) {
      return <String, dynamic>{
        'summary': Map<String, dynamic>.from(summary),
      };
    }
    return <String, dynamic>{};
  }

  /// Stable logical key identifying `(reportType, startDate, endDate)`.
  String get rangeKey => '${reportType.apiValue}|$startDate|$endDate';

  /// Normalized summary map for any report type.
  Map<String, dynamic> get summary {
    final raw = data['summary'];
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    return <String, dynamic>{};
  }

  /// Category list for `products` and `category` reports.
  List<Map<String, dynamic>> get categories {
    final raw = data['categories'];
    if (raw is List) {
      return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return const [];
  }

  /// Hourly rows for `hourly` reports.
  List<Map<String, dynamic>> get hours {
    final raw = data['hours'];
    if (raw is List) {
      return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    return const [];
  }

  String get dateLabel {
    final raw = data['date']?.toString().trim() ?? '';
    if (raw.isNotEmpty) return raw;
    return startDate == endDate ? startDate : '$startDate to $endDate';
  }

  String get printedAtLabel {
    final dt = generatedAt.toLocal();
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  Map<String, dynamic> toJson() => {
        'report_type': reportType.apiValue,
        'job_id': jobId,
        'start_date': startDate,
        'end_date': endDate,
        'generated_at': generatedAt.toIso8601String(),
        'pdf_path': pdfPath,
        'pdf_file_name': pdfFileName,
        'json_path': jsonPath,
        'json_file_name': jsonFileName,
        'data': data,
      };

  factory SavedTodayReportData.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    final rawSummary = json['summary'];
    final Map<String, dynamic> resolvedData;
    if (rawData is Map) {
      resolvedData = Map<String, dynamic>.from(rawData);
    } else if (rawSummary is Map) {
      resolvedData = <String, dynamic>{
        'summary': Map<String, dynamic>.from(rawSummary),
      };
    } else {
      resolvedData = <String, dynamic>{};
    }

    return SavedTodayReportData(
      reportType: PosReportType.fromApiValue(json['report_type']?.toString()),
      jobId: json['job_id'] is int
          ? json['job_id'] as int
          : int.tryParse('${json['job_id']}') ?? 0,
      startDate: json['start_date']?.toString() ?? '',
      endDate: json['end_date']?.toString() ?? '',
      generatedAt: DateTime.tryParse(json['generated_at']?.toString() ?? '') ??
          DateTime.now(),
      pdfPath: json['pdf_path']?.toString() ?? '',
      pdfFileName: json['pdf_file_name']?.toString() ?? '',
      jsonPath: json['json_path']?.toString() ?? '',
      jsonFileName: json['json_file_name']?.toString() ?? '',
      data: resolvedData,
    );
  }
}

/// Metadata for a locally downloaded background report PDF stored in `IQ POS/Reports/`.
class SavedPdfReportItem {
  final PosReportType reportType;
  final String fileName;
  final String filePath;
  final String startDate;
  final String endDate;
  final DateTime generatedAt;
  final int sizeBytes;

  const SavedPdfReportItem({
    required this.reportType,
    required this.fileName,
    required this.filePath,
    required this.startDate,
    required this.endDate,
    required this.generatedAt,
    required this.sizeBytes,
  });

  String get dateRangeLabel {
    if (startDate.isEmpty && endDate.isEmpty) return 'Saved Report';
    if (endDate.isEmpty || startDate == endDate) return startDate;
    return '$startDate to $endDate';
  }

  String get generatedAtLabel {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final local = generatedAt.toLocal();
    final day = local.day.toString().padLeft(2, '0');
    final month = months[local.month - 1];
    final year = local.year;
    final hour12 =
        local.hour == 0 ? 12 : (local.hour > 12 ? local.hour - 12 : local.hour);
    final minute = local.minute.toString().padLeft(2, '0');
    final amPm = local.hour >= 12 ? 'PM' : 'AM';
    return '$day $month $year, $hour12:$minute $amPm';
  }
}

/// Manages local storage for background-generated reports inside `IQ POS`:
/// - `IQ POS/Reports/` for permanently preserved timestamped PDFs.
/// - `IQ POS/DataJson/` for temporary per-report timestamped JSON files deleted
///   only after that specific report is viewed (never shared `Latest_Report_Data.json`).
class TodayReportStorage {
  TodayReportStorage._();
  static final TodayReportStorage instance = TodayReportStorage._();

  Future<Directory> resolveReportsDirectory() =>
      ExportStorage.instance.resolveTodaysReportsDirectory();

  Future<Directory> resolveDataJsonDirectory() =>
      ExportStorage.instance.resolveDataJsonDirectory();

  String _formatDateSegment(String startDate, String endDate) {
    final cleanStart = startDate.replaceAll(RegExp(r'[^0-9-]'), '');
    final cleanEnd = endDate.replaceAll(RegExp(r'[^0-9-]'), '');
    if (cleanEnd.isEmpty || cleanStart == cleanEnd) return cleanStart;
    return '${cleanStart}_to_$cleanEnd';
  }

  String _formatTimestampSegment(DateTime dt) {
    final local = dt.toLocal();
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$y-$m-${d}_$hh-$mm-$ss';
  }

  String generateTimestampedStem({
    PosReportType reportType = PosReportType.today,
    required String startDate,
    required String endDate,
    DateTime? timestamp,
  }) {
    final datePart = _formatDateSegment(startDate, endDate);
    final stampPart = _formatTimestampSegment(timestamp ?? DateTime.now());
    return '${reportType.filePrefix}_${datePart}_$stampPart';
  }

  String generateTimestampedPdfName({
    PosReportType reportType = PosReportType.today,
    required String startDate,
    required String endDate,
    DateTime? timestamp,
  }) {
    final stem = generateTimestampedStem(
      reportType: reportType,
      startDate: startDate,
      endDate: endDate,
      timestamp: timestamp,
    );
    return '$stem.pdf';
  }

  String generateTimestampedJsonName({
    PosReportType reportType = PosReportType.today,
    required String startDate,
    required String endDate,
    DateTime? timestamp,
  }) {
    final stem = generateTimestampedStem(
      reportType: reportType,
      startDate: startDate,
      endDate: endDate,
      timestamp: timestamp,
    );
    return '$stem.json';
  }

  Future<String> _resolveUniqueStem(
    Directory pdfDir,
    Directory jsonDir,
    String baseStem,
  ) async {
    var candidate = baseStem;
    var index = 1;
    while (await File(p.join(pdfDir.path, '$candidate.pdf')).exists() ||
        await File(p.join(jsonDir.path, '$candidate.json')).exists()) {
      candidate = '${baseStem}_$index';
      index += 1;
    }
    return candidate;
  }

  /// Saves a timestamped PDF into `IQ POS/Reports/` and its corresponding
  /// temporary JSON payload into `IQ POS/DataJson/`.
  /// Existing PDFs inside `IQ POS/Reports/` are never deleted or overwritten.
  Future<SavedTodayReportData> saveGeneratedReport({
    PosReportType reportType = PosReportType.today,
    required int jobId,
    required String startDate,
    required String endDate,
    required Uint8List pdfBytes,
    Map<String, dynamic>? data,
    Map<String, dynamic>? summary,
    DateTime? timestamp,
  }) async {
    if (pdfBytes.isEmpty) {
      throw ArgumentError('Generated PDF bytes cannot be empty.');
    }

    final generatedAt = timestamp ?? DateTime.now();
    final pdfDir = await resolveReportsDirectory();
    final jsonDir = await resolveDataJsonDirectory();

    if (!await pdfDir.exists()) {
      await pdfDir.create(recursive: true);
    }
    if (!await jsonDir.exists()) {
      await jsonDir.create(recursive: true);
    }

    final baseStem = generateTimestampedStem(
      reportType: reportType,
      startDate: startDate,
      endDate: endDate,
      timestamp: generatedAt,
    );
    final uniqueStem = await _resolveUniqueStem(pdfDir, jsonDir, baseStem);
    final uniquePdfName = '$uniqueStem.pdf';
    final uniqueJsonName = '$uniqueStem.json';

    final pdfFile = File(p.join(pdfDir.path, uniquePdfName));
    await pdfFile.writeAsBytes(pdfBytes, flush: true);

    try {
      await ExportStorage.instance.mirrorTodayReportPdfToSharedStorage(
        bytes: pdfBytes,
        fileName: uniquePdfName,
      );
    } catch (e) {
      debugPrint('TodayReportStorage shared mirror notice: $e');
    }

    final jsonFile = File(p.join(jsonDir.path, uniqueJsonName));
    final record = SavedTodayReportData(
      reportType: reportType,
      jobId: jobId,
      startDate: startDate,
      endDate: endDate,
      generatedAt: generatedAt,
      pdfPath: pdfFile.path,
      pdfFileName: uniquePdfName,
      jsonPath: jsonFile.path,
      jsonFileName: uniqueJsonName,
      data: data,
      summary: summary,
    );

    final tmpJsonFile = File('${jsonFile.path}.tmp');
    try {
      await tmpJsonFile.writeAsString(jsonEncode(record.toJson()), flush: true);
      if (await jsonFile.exists()) {
        await jsonFile.delete();
      }
      await tmpJsonFile.rename(jsonFile.path);
    } catch (e) {
      try {
        if (await tmpJsonFile.exists()) {
          await tmpJsonFile.delete();
        }
      } catch (_) {}
      rethrow;
    }

    return record;
  }

  /// Reads one specific temporary JSON report file from `IQ POS/DataJson/`.
  Future<SavedTodayReportData?> readReportData(String jsonPath) async {
    if (kIsWeb || jsonPath.trim().isEmpty) return null;
    try {
      final file = File(jsonPath);
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      if ((map['json_path']?.toString().trim().isEmpty ?? true)) {
        map['json_path'] = file.path;
      }
      if ((map['json_file_name']?.toString().trim().isEmpty ?? true)) {
        map['json_file_name'] = p.basename(file.path);
      }
      return SavedTodayReportData.fromJson(map);
    } catch (e) {
      debugPrint('TodayReportStorage.readReportData warning: $e');
      return null;
    }
  }

  /// Lists all unviewed temporary report JSON files inside `IQ POS/DataJson/`,
  /// sorted newest first.
  Future<List<SavedTodayReportData>> listPendingJsonReports() async {
    if (kIsWeb) return const [];
    try {
      final jsonDir = await resolveDataJsonDirectory();
      if (!await jsonDir.exists()) return const [];
      final items = <SavedTodayReportData>[];
      await for (final entity in jsonDir.list(followLinks: false)) {
        if (entity is! File) continue;
        final ext = p.extension(entity.path).toLowerCase();
        if (ext != '.json') continue;
        final parsed = await readReportData(entity.path);
        if (parsed != null) {
          items.add(parsed);
        }
      }
      items.sort((a, b) => b.generatedAt.compareTo(a.generatedAt));
      return items;
    } catch (e) {
      debugPrint('TodayReportStorage.listPendingJsonReports warning: $e');
      return const [];
    }
  }

  static final RegExp _pdfRangeStemPattern = RegExp(
    r'^(?:Todays|Today|Products?|Categor(?:y|ies)|Hourly)_Report_(\d{4}-\d{2}-\d{2})(?:_to_(\d{4}-\d{2}-\d{2}))?_(\d{4})-(\d{2})-(\d{2})_(\d{2})-(\d{2})-(\d{2})(?:_\d+)?$',
    caseSensitive: false,
  );
  static final RegExp _anyRangePattern = RegExp(
    r'(\d{4}-\d{2}-\d{2})(?:_to_(\d{4}-\d{2}-\d{2}))?',
  );

  static PosReportType? detectReportTypeFromFileName(String fileName) {
    final lower = p.basename(fileName).toLowerCase();
    if (lower.startsWith('todays_report_') ||
        lower.startsWith('today_report_')) {
      return PosReportType.today;
    }
    if (lower.startsWith('product_report_') ||
        lower.startsWith('products_report_')) {
      return PosReportType.products;
    }
    if (lower.startsWith('category_report_') ||
        lower.startsWith('categories_report_')) {
      return PosReportType.category;
    }
    if (lower.startsWith('hourly_report_')) {
      return PosReportType.hourly;
    }
    return null;
  }

  /// Lists all locally downloaded report PDFs inside `IQ POS/Reports/`
  /// (plus any pre-existing legacy `IQ POS/Today's Reports/` folder so older
  /// PDFs remain accessible without creating the legacy folder), sorted newest first.
  Future<List<SavedPdfReportItem>> listSavedPdfReports() async {
    if (kIsWeb) return const [];
    final items = <SavedPdfReportItem>[];
    final seenPaths = <String>{};

    final primaryDir = await resolveReportsDirectory();
    final candidateDirs = <Directory>[primaryDir];
    final legacyDir = Directory(
      p.join(primaryDir.parent.path, "Today's Reports"),
    );
    if (p.normalize(legacyDir.path).toLowerCase() !=
        p.normalize(primaryDir.path).toLowerCase()) {
      candidateDirs.add(legacyDir);
    }

    for (final dir in candidateDirs) {
      if (!await dir.exists()) continue;
      try {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File) continue;
          if (p.extension(entity.path).toLowerCase() != '.pdf') continue;
          final normalizedPath = p.normalize(entity.path);
          if (!seenPaths.add(normalizedPath)) continue;

          final fileName = p.basename(entity.path);
          final reportType = detectReportTypeFromFileName(fileName);
          if (reportType == null) continue;

          final stat = await entity.stat();
          final stem = p.basenameWithoutExtension(fileName);
          String startDate = '';
          String endDate = '';
          DateTime generatedAt = stat.modified;

          final m = _pdfRangeStemPattern.firstMatch(stem);
          if (m != null) {
            startDate = m.group(1) ?? '';
            endDate = m.group(2) ?? startDate;
            final y = int.tryParse(m.group(3) ?? '');
            final mo = int.tryParse(m.group(4) ?? '');
            final d = int.tryParse(m.group(5) ?? '');
            final hh = int.tryParse(m.group(6) ?? '');
            final mm = int.tryParse(m.group(7) ?? '');
            final ss = int.tryParse(m.group(8) ?? '');
            if (y != null &&
                mo != null &&
                d != null &&
                hh != null &&
                mm != null &&
                ss != null) {
              generatedAt = DateTime(y, mo, d, hh, mm, ss);
            }
          } else {
            final fallbackRange = _anyRangePattern.firstMatch(stem);
            if (fallbackRange != null) {
              startDate = fallbackRange.group(1) ?? '';
              endDate = fallbackRange.group(2) ?? startDate;
            }
          }

          items.add(
            SavedPdfReportItem(
              reportType: reportType,
              fileName: fileName,
              filePath: entity.path,
              startDate: startDate,
              endDate: endDate,
              generatedAt: generatedAt,
              sizeBytes: stat.size,
            ),
          );
        }
      } catch (e) {
        debugPrint('TodayReportStorage.listSavedPdfReports warning: $e');
      }
    }

    items.sort((a, b) {
      final cmp = b.generatedAt.compareTo(a.generatedAt);
      if (cmp != 0) return cmp;
      return b.fileName.compareTo(a.fileName);
    });
    return items;
  }

  /// Deletes ONLY the specified temporary JSON file inside `IQ POS/DataJson/`
  /// after viewing or dismissing it, leaving all PDFs and other JSON files intact.
  Future<bool> deleteTempJsonFile(String? jsonPath) async {
    if (kIsWeb || jsonPath == null || jsonPath.trim().isEmpty) return false;
    try {
      final file = File(jsonPath);
      if (await file.exists()) {
        await file.delete();
        return true;
      }
    } catch (e) {
      debugPrint('TodayReportStorage.deleteTempJsonFile warning: $e');
    }
    return false;
  }
}
