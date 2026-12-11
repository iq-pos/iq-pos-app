import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

// ══════════════════════════════════════════════════════
//  EXPORT STORAGE
//
//  Where a file the POS produces *for a person* is put.
//
//      export
//        ↓
//      IQ POS/Barcode PDF        ← created if missing, reused if not
//        ↓
//      IQ POS/Barcode PDF/barcodes-2026-08-12-143000.pdf
//
//  One folder, always the same one, made by the app rather than chosen in a
//  dialog. An operator printing labels for a new delivery should find last
//  week's sheet next to this one, and "wherever the Save box happened to be
//  pointing" is not a place anybody can be told to look.
//
//  The device root under it differs, because "somewhere the File Manager shows"
//  is not the same directory everywhere:
//
//      Windows / macOS / Linux → Documents/IQ POS/Barcode PDF
//      Android                 → Downloads/IQ POS/Barcode PDF
//
//  Android is the awkward one. Since Android 10 an app cannot create a folder
//  in shared storage with the file API at all, so the write goes through the
//  `pos/file_export` channel and MediaStore, which can — and needs no storage
//  permission to do it. If that fails, the export is still written, into the
//  app's own documents directory, because a sheet saved somewhere awkward beats
//  an export that did not happen.
// ══════════════════════════════════════════════════════

/// Where a saved export ended up.
class SavedExport {
  /// The full path, as it would be typed to find the file.
  final String path;

  /// Whether it landed in shared storage — the File Manager folder — rather
  /// than in the app's private directory.
  final bool isShared;

  const SavedExport({required this.path, required this.isShared});
}

class ExportStorage {
  ExportStorage._();
  static final ExportStorage instance = ExportStorage._();

  /// The app's own folder, under whichever root the platform exposes.
  static const String appFolder = 'IQ POS';

  /// The barcode sheets' folder inside it.
  static const String barcodePdfFolder = 'Barcode PDF';

  /// `IQ POS/Barcode PDF`, as path segments.
  static const List<String> barcodePdfPath = [appFolder, barcodePdfFolder];

  /// The uploaded label logos folder inside [appFolder].
  static const String logoFolder = 'Logo';

  /// `IQ POS/Logo`, as path segments.
  static const List<String> logoPath = [appFolder, logoFolder];

  /// The table QR code sheets' folder inside it.
  static const String tableQrPdfFolder = 'Table QR Codes';

  /// `IQ POS/Table QR Codes`, as path segments.
  static const List<String> tableQrPdfPath = [appFolder, tableQrPdfFolder];

  /// The analytics / report PDF folder inside [appFolder].
  static const String reportsFolder = 'Reports';

  /// `IQ POS/Reports`, as path segments.
  static const List<String> reportsPath = [appFolder, reportsFolder];

  /// The background-generated PDF reports folder inside [appFolder] (`IQ POS/Reports`).
  static const String todaysReportsFolder = reportsFolder;

  /// `IQ POS/Reports`, as path segments.
  static const List<String> todaysReportsPath = [appFolder, todaysReportsFolder];

  /// The temporary frontend JSON report-data folder inside [appFolder].
  static const String dataJsonFolder = 'DataJson';

  /// `IQ POS/DataJson`, as path segments.
  static const List<String> dataJsonPath = [appFolder, dataJsonFolder];

  static const MethodChannel _channel = MethodChannel('pos/file_export');

  /// Stands in for the platform's document root, for tests.
  ///
  /// The real one comes from `path_provider`, which needs a running platform
  /// and cannot answer inside a test — without this seam the folder creation
  /// and the write, which are the whole point of this file, would go untested.
  @visibleForTesting
  static String? rootOverride;

  /// Writes [bytes] into `IQ POS/Barcode PDF`, creating the folder if it is not
  /// already there.
  Future<SavedExport> saveBarcodePdf({
    required Uint8List bytes,
    required String fileName,
  }) {
    return save(
      bytes: bytes,
      fileName: fileName,
      folders: barcodePdfPath,
      mimeType: 'application/pdf',
    );
  }

  /// Writes [bytes] into `IQ POS/Table QR Codes`, creating the folder if it is not
  /// already there.
  Future<SavedExport> saveTableQrPdf({
    required Uint8List bytes,
    required String fileName,
  }) {
    return save(
      bytes: bytes,
      fileName: fileName,
      folders: tableQrPdfPath,
      mimeType: 'application/pdf',
    );
  }

  /// Writes [bytes] into `IQ POS/Reports`, creating the folder if it is not
  /// already there.
  Future<SavedExport> saveReportPdf({
    required Uint8List bytes,
    required String fileName,
  }) {
    return save(
      bytes: bytes,
      fileName: fileName,
      folders: reportsPath,
      mimeType: 'application/pdf',
    );
  }

  /// Resolves the `IQ POS/Logo` directory path at the same level as
  /// `IQ POS/Barcode PDF` **without creating it on disk**.
  Future<Directory> resolveLogoDirectory() async {
    final root = rootOverride ?? (await getApplicationDocumentsDirectory()).path;
    return Directory(p.joinAll([root, ...logoPath]));
  }

  /// Best-effort mirror of a newly saved logo into Android shared Downloads so
  /// it appears under `Downloads/IQ POS/Logo` alongside `Barcode PDF`.
  Future<void> mirrorLogoToSharedStorage({
    required Uint8List bytes,
    required String fileName,
    required String mimeType,
  }) async {
    if (rootOverride != null || kIsWeb || !Platform.isAndroid) return;
    await save(
      bytes: bytes,
      fileName: fileName,
      folders: logoPath,
      mimeType: mimeType,
    );
  }

  /// Resolves `IQ POS/Reports` alongside `IQ POS/Barcode PDF` and `IQ POS/Logo`
  /// without creating it on disk.
  Future<Directory> resolveReportsDirectory() async {
    final root = rootOverride ?? (await getApplicationDocumentsDirectory()).path;
    return Directory(p.joinAll([root, ...reportsPath]));
  }

  /// Resolves `IQ POS/Reports` without creating it on disk.
  Future<Directory> resolveTodaysReportsDirectory() async {
    final root = rootOverride ?? (await getApplicationDocumentsDirectory()).path;
    return Directory(p.joinAll([root, ...todaysReportsPath]));
  }

  /// Resolves `IQ POS/DataJson` without creating it on disk.
  Future<Directory> resolveDataJsonDirectory() async {
    final root = rootOverride ?? (await getApplicationDocumentsDirectory()).path;
    return Directory(p.joinAll([root, ...dataJsonPath]));
  }

  /// Best-effort mirror of a background-generated report PDF into Android shared
  /// Downloads so it appears under `Downloads/IQ POS/Reports`.
  Future<void> mirrorTodayReportPdfToSharedStorage({
    required Uint8List bytes,
    required String fileName,
  }) async {
    if (rootOverride != null || kIsWeb || !Platform.isAndroid) return;
    await save(
      bytes: bytes,
      fileName: fileName,
      folders: todaysReportsPath,
      mimeType: 'application/pdf',
    );
  }

  /// Open a file with the default system application (e.g. PDF viewer).
  static Future<bool> openFile(String filePath) async {
    if (kIsWeb) return false;
    try {
      if (Platform.isWindows) {
        await Process.run('cmd', ['/c', 'start', '', filePath]);
        return true;
      } else if (Platform.isMacOS) {
        await Process.run('open', [filePath]);
        return true;
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [filePath]);
        return true;
      }
    } catch (e) {
      debugPrint('ExportStorage: Failed to open file: $e');
    }
    return false;
  }

  /// Reveal or open a folder in the native file manager (e.g. Windows Explorer).
  static Future<bool> openFolder(String filePath) async {
    if (kIsWeb) return false;
    try {
      if (Platform.isWindows) {
        await Process.run('explorer.exe', ['/select,', filePath]);
        return true;
      } else if (Platform.isMacOS) {
        await Process.run('open', ['-R', filePath]);
        return true;
      } else if (Platform.isLinux) {
        final dir = File(filePath).existsSync() ? File(filePath).parent.path : filePath;
        await Process.run('xdg-open', [dir]);
        return true;
      }
    } catch (e) {
      debugPrint('ExportStorage: Failed to open folder: $e');
    }
    return false;
  }

  /// Writes [bytes] into [folders] under the device's document root.
  ///
  /// Throws only when neither shared nor private storage would take the file —
  /// at that point there is nothing left to fall back to, and the caller has to
  /// tell the operator the export failed.
  Future<SavedExport> save({
    required Uint8List bytes,
    required String fileName,
    required List<String> folders,
    String mimeType = 'application/octet-stream',
  }) async {
    if (rootOverride == null && !kIsWeb && Platform.isAndroid) {
      final shared = await _saveToSharedStorage(
        bytes: bytes,
        fileName: fileName,
        folders: folders,
        mimeType: mimeType,
      );
      if (shared != null) return SavedExport(path: shared, isShared: true);
    }

    final root = rootOverride ?? (await getApplicationDocumentsDirectory()).path;
    final directory = Directory(p.joinAll([root, ...folders]));

    // `create(recursive: true)` is the create-or-reuse in one call: it makes
    // the levels that are missing and returns quietly for the ones that are
    // not, so a second export never produces a second folder.
    await directory.create(recursive: true);

    final file = File(p.join(directory.path, fileName));
    await file.writeAsBytes(bytes, flush: true);

    // Only Android has a shared folder that this path is *not* — everywhere
    // else the documents root is the folder the operator browses to.
    final isShared = kIsWeb || !Platform.isAndroid;
    return SavedExport(path: file.path, isShared: isShared);
  }

  /// The Downloads-folder write, or null when the platform would not do it.
  Future<String?> _saveToSharedStorage({
    required Uint8List bytes,
    required String fileName,
    required List<String> folders,
    required String mimeType,
  }) async {
    try {
      return await _channel.invokeMethod<String>('saveToDownloads', {
        'folder': folders.join('/'),
        'fileName': fileName,
        'bytes': bytes,
        'mimeType': mimeType,
      });
    } catch (error) {
      // Missing channel, a device with no shared storage mounted, a denied
      // legacy permission — all of them mean the same thing here: write it
      // privately instead and let the caller report where it went.
      debugPrint('Shared-storage export unavailable, using app storage: $error');
      return null;
    }
  }
}
