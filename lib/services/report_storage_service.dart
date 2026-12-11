import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/report_file_item.dart';

/// Service for managing local `IQ POS/Analytics Report` storage, file scanning, and saving.
class ReportStorageService {
  ReportStorageService._();
  static final ReportStorageService instance = ReportStorageService._();

  static const String appFolder = 'IQ POS';
  static const String reportsFolder = 'Analytics Report';
  static const MethodChannel _exportChannel = MethodChannel('pos/file_export');

  /// For testing: stands in for the base directory so tests don't require platform channels.
  @visibleForTesting
  static String? rootOverride;

  /// Resolves the primary directory for storing analytics reports: `IQ POS/Analytics Report`.
  Future<Directory> getReportsDirectory() async {
    if (rootOverride != null) {
      final targetDir = Directory(p.join(rootOverride!, appFolder, reportsFolder));
      if (!targetDir.existsSync()) {
        targetDir.createSync(recursive: true);
      }
      return targetDir;
    }

    Directory? baseDir;
    try {
      baseDir = await getDownloadsDirectory();
    } catch (_) {
      // getDownloadsDirectory may throw on unsupported platforms
    }

    baseDir ??= await getApplicationDocumentsDirectory();

    final targetDir = Directory(p.join(baseDir.path, appFolder, reportsFolder));
    if (!targetDir.existsSync()) {
      targetDir.createSync(recursive: true);
    }
    return targetDir;
  }

  /// Generates a unique timestamp-based filename.
  ///
  /// Formats dynamic analytics report filename according to user requirements:
  /// Single date: `Analytics Report - September 7 - 2026-09-13 19-15-30.pdf`
  /// Date range: `Analytics Report - September 7 to September 12 - 2026-09-13 19-15-30.pdf`
  String generateAnalyticsReportFileName({
    required DateTime startDate,
    required DateTime endDate,
    DateTime? timestamp,
  }) {
    const months = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];
    final now = timestamp ?? DateTime.now();
    final timeStr =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}-${now.minute.toString().padLeft(2, '0')}-${now.second.toString().padLeft(2, '0')}';

    final isSingleDate = startDate.year == endDate.year &&
        startDate.month == endDate.month &&
        startDate.day == endDate.day;

    final datePart = isSingleDate
        ? '${months[startDate.month - 1]} ${startDate.day}'
        : '${months[startDate.month - 1]} ${startDate.day} to ${months[endDate.month - 1]} ${endDate.day}';

    return 'Analytics Report - $datePart - $timeStr.pdf';
  }

  /// Produces e.g. `Analytics_Report_2026-09-13_09-15-32.pdf`.
  String generateTimestampedFileName({
    String prefix = 'Analytics_Report',
    String extension = '.pdf',
  }) {
    final now = DateTime.now();
    final datePart =
        '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final timePart =
        '${now.hour.toString().padLeft(2, '0')}-${now.minute.toString().padLeft(2, '0')}-${now.second.toString().padLeft(2, '0')}';
    return '${prefix}_${datePart}_$timePart$extension';
  }

  /// Ensures a generated filename is unique within [dir].
  Future<String> resolveUniqueFileName(Directory dir, String baseFileName) async {
    final baseWithoutExt = p.basenameWithoutExtension(baseFileName);
    final ext = p.extension(baseFileName);

    var candidate = baseFileName;
    var counter = 1;

    while (File(p.join(dir.path, candidate)).existsSync()) {
      candidate = '$baseWithoutExt ($counter)$ext';
      counter++;
    }

    return candidate;
  }

  /// Saves [bytes] as a report in `IQ POS/Analytics Report/`.
  Future<ReportFileItem> saveReportBytes({
    required Uint8List bytes,
    required String fileName,
  }) async {
    final reportsDir = await getReportsDirectory();
    final ext = p.extension(fileName).isEmpty ? '.pdf' : p.extension(fileName);
    final normalized = p.extension(fileName).isEmpty ? '$fileName$ext' : fileName;
    final uniqueName = await resolveUniqueFileName(reportsDir, normalized);
    final targetFile = File(p.join(reportsDir.path, uniqueName));

    await targetFile.writeAsBytes(bytes, flush: true);

    // On Android, optionally notify MediaStore via the existing channel if present
    if (!kIsWeb && Platform.isAndroid) {
      try {
        await _exportChannel.invokeMethod('saveToDownloads', {
          'folder': '$appFolder/$reportsFolder',
          'fileName': uniqueName,
          'bytes': bytes,
          'mimeType': 'application/pdf',
        });
      } catch (e) {
        debugPrint('Android MediaStore sync notice: $e');
      }
    }

    final stat = await targetFile.stat();
    return ReportFileItem(
      name: uniqueName,
      path: targetFile.path,
      sizeBytes: stat.size,
      modified: stat.modified,
      extension: p.extension(uniqueName).replaceAll('.', ''),
    );
  }

  /// Automatically scans the reports folder and returns all files sorted newest first.
  Future<List<ReportFileItem>> listReports() async {
    final items = <ReportFileItem>[];
    final seenPaths = <String>{};

    // Primary directory: Downloads/IQ POS/Analytics Report
    final primaryDir = await getReportsDirectory();
    await _scanDirectory(primaryDir, items, seenPaths);

    // Also check standard Documents directories (for files saved on Windows/desktop)
    if (rootOverride == null && !kIsWeb && Platform.isWindows) {
      final userProfile = Platform.environment['USERPROFILE'];
      if (userProfile != null && userProfile.isNotEmpty) {
        final docCandidates = [
          Directory(p.join(userProfile, 'Documents', 'IQ POS', 'Analytics Report')),
          Directory(p.join(userProfile, 'Documents', 'IQPOS', 'Analytics Report')),
        ];

        for (final dir in docCandidates) {
          if (dir.existsSync() && dir.path != primaryDir.path) {
            await _scanDirectory(dir, items, seenPaths);
          }
        }
      }
    }

    // Sort by modified date descending (newest first)
    items.sort((a, b) => b.modified.compareTo(a.modified));
    return items;
  }

  Future<void> _scanDirectory(
    Directory dir,
    List<ReportFileItem> destination,
    Set<String> seenPaths,
  ) async {
    if (!dir.existsSync()) return;

    try {
      final entities = dir.listSync(followLinks: false);
      for (final entity in entities) {
        if (entity is File) {
          final normalizedPath = p.normalize(entity.path);
          if (seenPaths.contains(normalizedPath)) continue;
          seenPaths.add(normalizedPath);

          try {
            final stat = entity.statSync();
            final name = p.basename(entity.path);
            final ext = p.extension(entity.path).replaceAll('.', '');

            destination.add(
              ReportFileItem(
                name: name,
                path: entity.path,
                sizeBytes: stat.size,
                modified: stat.modified,
                extension: ext,
              ),
            );
          } catch (e) {
            debugPrint('Error reading file stat: $e');
          }
        }
      }
    } catch (e) {
      debugPrint('Error scanning directory ${dir.path}: $e');
    }
  }

  /// Reveal or open the directory in the platform file explorer.
  Future<bool> openNativeFolder() async {
    if (kIsWeb) return false;
    try {
      final dir = await getReportsDirectory();
      if (Platform.isWindows) {
        await Process.run('explorer.exe', [dir.path]);
        return true;
      } else if (Platform.isMacOS) {
        await Process.run('open', [dir.path]);
        return true;
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [dir.path]);
        return true;
      }
    } catch (e) {
      debugPrint('Could not open folder: $e');
    }
    return false;
  }
}
