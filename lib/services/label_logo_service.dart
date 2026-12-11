import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'export_storage.dart';

/// Text alignment options for optional header text above a printed logo label.
enum LogoTextAlignment {
  left('left', 'Left'),
  center('center', 'Center'),
  right('right', 'Right');

  final String key;
  final String label;

  const LogoTextAlignment(this.key, this.label);

  static LogoTextAlignment fromKey(String? raw) {
    final k = (raw ?? '').trim().toLowerCase();
    for (final value in LogoTextAlignment.values) {
      if (value.key == k) return value;
    }
    return LogoTextAlignment.center;
  }
}

/// One logo image saved inside `IQ POS/Logo`.
class SavedLabelLogo {
  final String fileName;
  final String path;
  final DateTime modifiedAt;

  const SavedLabelLogo({
    required this.fileName,
    required this.path,
    required this.modifiedAt,
  });

  File get file => File(path);
}

/// Persisted configuration for independent Logo & Text printing on a label printer.
class LogoLabelConfig {
  final bool printLogoEnabled;
  final String? selectedLogoPath;
  final String topText;
  final LogoTextAlignment alignment;

  const LogoLabelConfig({
    this.printLogoEnabled = true,
    this.selectedLogoPath,
    this.topText = '',
    this.alignment = LogoTextAlignment.center,
  });

  LogoLabelConfig copyWith({
    bool? printLogoEnabled,
    String? selectedLogoPath,
    bool clearSelectedLogo = false,
    String? topText,
    LogoTextAlignment? alignment,
  }) {
    return LogoLabelConfig(
      printLogoEnabled: printLogoEnabled ?? this.printLogoEnabled,
      selectedLogoPath:
          clearSelectedLogo ? null : (selectedLogoPath ?? this.selectedLogoPath),
      topText: topText ?? this.topText,
      alignment: alignment ?? this.alignment,
    );
  }

  Map<String, dynamic> toJson() => {
        'print_logo_enabled': printLogoEnabled,
        'selected_logo_path': selectedLogoPath,
        'top_text': topText,
        'alignment': alignment.key,
      };

  factory LogoLabelConfig.fromJson(Map<String, dynamic> json) {
    return LogoLabelConfig(
      printLogoEnabled: json['print_logo_enabled'] is bool
          ? json['print_logo_enabled'] as bool
          : true,
      selectedLogoPath: json['selected_logo_path'] as String?,
      topText: (json['top_text'] as String?) ?? '',
      alignment: LogoTextAlignment.fromKey(json['alignment'] as String?),
    );
  }
}

/// Outcome of picking and storing a new label logo inside `IQ POS/Logo`.
class AddLogoResult {
  final bool cancelled;
  final SavedLabelLogo? savedLogo;
  final String? error;

  const AddLogoResult({
    this.cancelled = false,
    this.savedLogo,
    this.error,
  });

  const AddLogoResult.cancelled()
      : cancelled = true,
        savedLogo = null,
        error = null;

  const AddLogoResult.failure(String message)
      : cancelled = false,
        savedLogo = null,
        error = message;

  const AddLogoResult.success(SavedLabelLogo logo)
      : cancelled = false,
        savedLogo = logo,
        error = null;

  bool get isSuccess => savedLogo != null && error == null;
}

/// Manages the dedicated `IQ POS/Logo` folder and independent Logo & Text
/// label configuration without altering `Barcode PDF` or existing product labels.
class LabelLogoService {
  LabelLogoService._();
  static final LabelLogoService instance = LabelLogoService._();

  static const List<String> allowedExtensions = [
    'png',
    'jpg',
    'jpeg',
    'gif',
    'webp',
    'bmp',
  ];

  static const int maxBytes = 5 * 1024 * 1024;
  static const String _prefsKeyPrefix = 'label_logo_config_v1_printer_';

  /// Overridable picker seam for deterministic unit/widget tests.
  @visibleForTesting
  Future<({String name, Uint8List bytes})?> Function()? pickImageOverride;

  /// Resolves `<root>/IQ POS/Logo` without creating it on disk.
  Future<Directory> resolveLogoDirectory() =>
      ExportStorage.instance.resolveLogoDirectory();

  /// Returns whether `IQ POS/Logo` currently exists on disk.
  Future<bool> logoFolderExists() async {
    if (kIsWeb) return false;
    final dir = await resolveLogoDirectory();
    return dir.exists();
  }

  /// Lists previously saved logo files inside `IQ POS/Logo`.
  ///
  /// Deliberately never creates the folder when absent so the folder is only
  /// created when the user uploads a new logo through the app.
  Future<List<SavedLabelLogo>> listSavedLogos() async {
    if (kIsWeb) return const [];
    final dir = await resolveLogoDirectory();
    if (!await dir.exists()) return const [];

    final logos = <SavedLabelLogo>[];
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final ext = p.extension(entity.path).replaceFirst('.', '').toLowerCase();
        if (!allowedExtensions.contains(ext)) continue;

        try {
          final stat = await entity.stat();
          logos.add(
            SavedLabelLogo(
              fileName: p.basename(entity.path),
              path: entity.path,
              modifiedAt: stat.modified,
            ),
          );
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('LabelLogoService.listSavedLogos warning: $e');
    }

    logos.sort((a, b) {
      final timeCmp = b.modifiedAt.compareTo(a.modifiedAt);
      if (timeCmp != 0) return timeCmp;
      return a.fileName.compareTo(b.fileName);
    });
    return logos;
  }

  /// Opens the device file picker and saves the chosen logo inside `IQ POS/Logo`.
  ///
  /// Creates `IQ POS/Logo` only after a valid image is selected. Cancelling or
  /// failing validation leaves disk folders untouched.
  Future<AddLogoResult> pickAndAddLogo() async {
    try {
      if (pickImageOverride != null) {
        final picked = await pickImageOverride!();
        if (picked == null) return const AddLogoResult.cancelled();
        return _validateAndStore(picked.bytes, picked.name);
      }

      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: allowedExtensions,
        allowMultiple: false,
        withData: true,
      );
      if (result == null || result.files.isEmpty) {
        return const AddLogoResult.cancelled();
      }

      final file = result.files.first;
      var bytes = file.bytes;
      if ((bytes == null || bytes.isEmpty) &&
          !kIsWeb &&
          file.path != null &&
          file.path!.isNotEmpty) {
        final diskFile = File(file.path!);
        if (await diskFile.exists()) {
          bytes = await diskFile.readAsBytes();
        }
      }

      if (bytes == null || bytes.isEmpty) {
        return const AddLogoResult.failure(
          'Selected image file could not be read. Please choose another image.',
        );
      }

      return _validateAndStore(bytes, file.name);
    } catch (e) {
      return AddLogoResult.failure('Could not add logo: $e');
    }
  }

  Future<AddLogoResult> _validateAndStore(
    Uint8List bytes,
    String fileName,
  ) async {
    if (bytes.isEmpty) {
      return const AddLogoResult.failure('Selected image file is empty.');
    }
    if (bytes.length > maxBytes) {
      return const AddLogoResult.failure(
        'Logo image is larger than 5 MB. Please choose a smaller image.',
      );
    }

    final saved = await saveLogoBytes(
      bytes: bytes,
      originalFileName: fileName,
    );
    return AddLogoResult.success(saved);
  }

  /// Writes [bytes] into `IQ POS/Logo`, creating the `Logo` directory only if
  /// it does not already exist and reusing it otherwise.
  Future<SavedLabelLogo> saveLogoBytes({
    required Uint8List bytes,
    required String originalFileName,
  }) async {
    if (bytes.isEmpty) {
      throw ArgumentError.value(bytes, 'bytes', 'Logo bytes cannot be empty.');
    }

    final dir = await resolveLogoDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final fileName = await _resolveUniqueFileName(dir, originalFileName);
    final target = File(p.join(dir.path, fileName));
    await target.writeAsBytes(bytes, flush: true);

    // On Android devices (excluding unit tests using rootOverride), mirror into
    // shared Downloads/IQ POS/Logo so it is visible in the device File Manager
    // alongside Barcode PDF while keeping app-docs readable without permissions.
    try {
      await ExportStorage.instance.mirrorLogoToSharedStorage(
        bytes: bytes,
        fileName: fileName,
        mimeType: _mimeTypeFor(fileName),
      );
    } catch (e) {
      debugPrint('LabelLogoService Android MediaStore notice: $e');
    }

    final stat = await target.stat();
    return SavedLabelLogo(
      fileName: fileName,
      path: target.path,
      modifiedAt: stat.modified,
    );
  }

  /// Reads raw bytes from a stored logo path, or null when missing/unreadable.
  Future<Uint8List?> readLogoFileBytes(String? path) async {
    if (kIsWeb || path == null || path.trim().isEmpty) return null;
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      return await file.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<LogoLabelConfig> loadConfig({required int printerId}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_prefsKeyPrefix$printerId');
      if (raw == null || raw.isEmpty) return const LogoLabelConfig();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return LogoLabelConfig.fromJson(decoded);
      }
      if (decoded is Map) {
        return LogoLabelConfig.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return const LogoLabelConfig();
  }

  Future<void> saveConfig(
    LogoLabelConfig config, {
    required int printerId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      '$_prefsKeyPrefix$printerId',
      jsonEncode(config.toJson()),
    );
  }

  Future<String> _resolveUniqueFileName(
    Directory dir,
    String rawName,
  ) async {
    final baseRaw = p.basenameWithoutExtension(rawName).trim();
    var ext = p.extension(rawName).replaceFirst('.', '').toLowerCase();
    if (!allowedExtensions.contains(ext)) {
      ext = 'png';
    }
    final sanitizedBase = baseRaw
        .replaceAll(RegExp(r'[^a-zA-Z0-9._ -]'), '_')
        .trim();
    final safeBase = sanitizedBase.isEmpty
        ? 'logo-${DateTime.now().millisecondsSinceEpoch}'
        : sanitizedBase;

    var candidate = '$safeBase.$ext';
    var counter = 1;
    while (await File(p.join(dir.path, candidate)).exists()) {
      candidate = '$safeBase ($counter).$ext';
      counter++;
    }
    return candidate;
  }

  String _mimeTypeFor(String fileName) {
    switch (p.extension(fileName).toLowerCase()) {
      case '.jpg':
      case '.jpeg':
        return 'image/jpeg';
      case '.gif':
        return 'image/gif';
      case '.webp':
        return 'image/webp';
      case '.bmp':
        return 'image/bmp';
      default:
        return 'image/png';
    }
  }
}
