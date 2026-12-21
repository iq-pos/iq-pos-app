import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../constants/app_constants.dart';
import '../utils/semantic_version.dart';

enum UpdateCheckStatus {
  upToDate,
  updateAvailable,
  error,
}

enum AppUpdateErrorKind {
  noInternet,
  apiFailure,
  invalidReleaseInfo,
  noApkAsset,
  downloadFailure,
  insufficientStorage,
  installPermissionDenied,
  installFailure,
}

class AppReleaseAsset {
  final int? id;
  final String name;
  final int sizeBytes;
  final String browserDownloadUrl;
  final String? proxyDownloadPath;

  const AppReleaseAsset({
    this.id,
    required this.name,
    required this.sizeBytes,
    required this.browserDownloadUrl,
    this.proxyDownloadPath,
  });

  /// Prefers backend authenticated proxy download for private repositories,
  /// falling back to direct URL when absent.
  String resolveDownloadUrl() {
    final proxy = proxyDownloadPath?.trim() ?? '';
    if (proxy.isNotEmpty) {
      if (proxy.startsWith('http://') || proxy.startsWith('https://')) {
        return proxy;
      }
      return '${AppConstants.baseUrl}$proxy';
    }
    return browserDownloadUrl;
  }
}

class AppReleaseInfo {
  final String tagName;
  final SemanticVersion version;
  final String releaseName;
  final String releaseNotes;
  final String? publishedAt;
  final AppReleaseAsset apkAsset;

  const AppReleaseInfo({
    required this.tagName,
    required this.version,
    required this.releaseName,
    required this.releaseNotes,
    this.publishedAt,
    required this.apkAsset,
  });
}

class AppUpdateCheckResult {
  final UpdateCheckStatus status;
  final String installedVersion;
  final String installedBuildNumber;
  final AppReleaseInfo? release;
  final bool isInstalledNewer;
  final AppUpdateErrorKind? errorKind;
  final String? errorMessage;

  const AppUpdateCheckResult({
    required this.status,
    required this.installedVersion,
    this.installedBuildNumber = '',
    this.release,
    this.isInstalledNewer = false,
    this.errorKind,
    this.errorMessage,
  });

  bool get isUpToDate => status == UpdateCheckStatus.upToDate;
  bool get hasUpdate => status == UpdateCheckStatus.updateAvailable;
  bool get hasError => status == UpdateCheckStatus.error;
}

class AppDownloadProgress {
  final int receivedBytes;
  final int totalBytes;

  const AppDownloadProgress({
    required this.receivedBytes,
    required this.totalBytes,
  });

  double? get fraction =>
      totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;

  int get percentage =>
      totalBytes > 0 ? ((receivedBytes / totalBytes) * 100).round().clamp(0, 100) : 0;

  String get formattedSize {
    if (totalBytes > 0) {
      return '${formatBytes(receivedBytes)} / ${formatBytes(totalBytes)}';
    }
    return '${formatBytes(receivedBytes)} downloaded';
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var idx = 0;
    while (value >= 1024 && idx < units.length - 1) {
      value /= 1024;
      idx++;
    }
    return idx == 0
        ? '${value.round()} ${units[idx]}'
        : '${value.toStringAsFixed(1)} ${units[idx]}';
  }
}

class AppInstallOutcome {
  final bool success;
  final AppUpdateErrorKind? errorKind;
  final String? message;
  final String? apkFilePath;

  const AppInstallOutcome({
    required this.success,
    this.errorKind,
    this.message,
    this.apkFilePath,
  });
}

/// Abstract platform adapter so native storage checks, permission queries, and
/// Android APK installation intents can be swapped cleanly in automated tests.
abstract class AppUpdatePlatformAdapter {
  bool get isWindowsPlatform;
  Future<({String version, String buildNumber})> getPackageVersion();
  Future<Directory> getDownloadDirectory();
  Future<int?> getAvailableStorageBytes(String directoryPath);
  Future<bool> canRequestPackageInstalls();
  Future<bool> requestInstallPermission();
  Future<AppInstallOutcome> installApk(String filePath);
}

class DefaultAppUpdatePlatformAdapter implements AppUpdatePlatformAdapter {
  static const MethodChannel _channel = MethodChannel('pos/app_update');

  @visibleForTesting
  Future<void> Function(String filePath)? windowsInstallerLauncher;

  @visibleForTesting
  VoidCallback? exitAppCallback;

  @override
  bool get isWindowsPlatform => !kIsWeb && Platform.isWindows;

  @override
  Future<({String version, String buildNumber})> getPackageVersion() async {
    final info = await PackageInfo.fromPlatform();
    return (version: info.version, buildNumber: info.buildNumber);
  }

  @override
  Future<Directory> getDownloadDirectory() async {
    // Use internal app cache directory (`cacheDir`), mapped by FileProvider
    // `<cache-path name="update_cache" path="." />` without needing any
    // external storage or MANAGE_EXTERNAL_STORAGE permission on any Android API.
    return getTemporaryDirectory();
  }

  @override
  Future<int?> getAvailableStorageBytes(String directoryPath) async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final bytes = await _channel.invokeMethod<int>(
        'getAvailableStorageBytes',
        {'path': directoryPath},
      );
      return bytes;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> canRequestPackageInstalls() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      final channelAllowed =
          await _channel.invokeMethod<bool>('canRequestPackageInstalls');
      return channelAllowed ?? false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestInstallPermission() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    if (await canRequestPackageInstalls()) return true;
    try {
      final granted = await _channel.invokeMethod<bool>(
        'openInstallPermissionSettings',
      );
      if (granted == true) return true;
    } catch (_) {}
    return canRequestPackageInstalls();
  }

  @override
  Future<AppInstallOutcome> installApk(String filePath) async {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isWindows)) {
      return AppInstallOutcome(
        success: false,
        errorKind: AppUpdateErrorKind.installFailure,
        message: 'In-app update installation is only supported on Android and Windows devices.',
        apkFilePath: filePath,
      );
    }

    final file = File(filePath);
    if (!await file.exists() || await file.length() <= 0) {
      return const AppInstallOutcome(
        success: false,
        errorKind: AppUpdateErrorKind.installFailure,
        message: 'Downloaded installer file could not be found on this device.',
      );
    }

    if (Platform.isWindows) {
      return _installWindowsUpdate(filePath);
    }

    final hasPermission = await canRequestPackageInstalls();
    if (!hasPermission) {
      return AppInstallOutcome(
        success: false,
        errorKind: AppUpdateErrorKind.installPermissionDenied,
        message:
            'Please allow "Install unknown apps" permission for IQ Pos, then tap Grant Install Permission.',
        apkFilePath: filePath,
      );
    }

    // Launch system package installer directly via scoped FileProvider channel.
    try {
      final ok = await _channel.invokeMethod<bool>(
        'installApk',
        {'filePath': filePath},
      );
      if (ok == true) {
        return AppInstallOutcome(success: true, apkFilePath: filePath);
      }
    } on PlatformException catch (e) {
      if (e.code == 'permission_denied') {
        return AppInstallOutcome(
          success: false,
          errorKind: AppUpdateErrorKind.installPermissionDenied,
          message: e.message ?? 'Install permission not granted.',
          apkFilePath: filePath,
        );
      }
      return AppInstallOutcome(
        success: false,
        errorKind: AppUpdateErrorKind.installFailure,
        message: e.message ?? 'Failed to launch Android APK installer.',
        apkFilePath: filePath,
      );
    } catch (e) {
      return AppInstallOutcome(
        success: false,
        errorKind: AppUpdateErrorKind.installFailure,
        message: 'Failed to install update: $e',
        apkFilePath: filePath,
      );
    }

    return AppInstallOutcome(
      success: false,
      errorKind: AppUpdateErrorKind.installFailure,
      message: 'Failed to launch Android APK installer.',
      apkFilePath: filePath,
    );
  }

  Future<AppInstallOutcome> _installWindowsUpdate(String filePath) async {
    final lower = filePath.toLowerCase();
    if (!lower.endsWith('.exe') && !lower.endsWith('.msix')) {
      return AppInstallOutcome(
        success: false,
        errorKind: AppUpdateErrorKind.installFailure,
        message: 'Unsupported Windows installer file format.',
        apkFilePath: filePath,
      );
    }

    try {
      if (windowsInstallerLauncher != null) {
        await windowsInstallerLauncher!(filePath);
      } else if (lower.endsWith('.exe')) {
        await Process.start(
          filePath,
          const ['/SILENT', '/CLOSEAPPLICATIONS'],
          mode: ProcessStartMode.detached,
        );
      } else {
        await Process.start(
          'cmd',
          ['/c', 'start', '', filePath],
          mode: ProcessStartMode.detached,
        );
      }

      if (exitAppCallback != null) {
        exitAppCallback!();
      } else {
        // Exit shortly after launching the installer so Windows releases the
        // file lock on flutter_frontend.exe and bundled DLLs.
        Future<void>.delayed(const Duration(milliseconds: 450), () => exit(0));
      }

      return AppInstallOutcome(success: true, apkFilePath: filePath);
    } catch (e) {
      return AppInstallOutcome(
        success: false,
        errorKind: AppUpdateErrorKind.installFailure,
        message: 'Failed to launch Windows installer: $e',
        apkFilePath: filePath,
      );
    }
  }
}

/// Manages version checks against the latest GitHub release (via backend proxy
/// for private repository auth), APK downloading with progress, and Android installation.
class AppUpdateService {
  AppUpdateService._();
  static final AppUpdateService instance = AppUpdateService._();

  static const int _minBufferBytes = 25 * 1024 * 1024; // 25 MB safety margin
  static const int _defaultRequiredBytes = 60 * 1024 * 1024;

  @visibleForTesting
  http.Client httpClient = http.Client();

  @visibleForTesting
  Dio? dioOverride;

  @visibleForTesting
  Future<void> Function({
    required String url,
    required String savePath,
    required CancelToken cancelToken,
    required void Function(int received, int total) onProgress,
  })? downloaderOverride;

  @visibleForTesting
  AppUpdatePlatformAdapter platformAdapter = DefaultAppUpdatePlatformAdapter();

  bool _isDownloading = false;
  CancelToken? _activeCancelToken;

  bool get isDownloading => _isDownloading;

  Dio _buildDio() {
    if (dioOverride != null) return dioOverride!;
    return Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(minutes: 5),
        headers: {
          ...AppConstants.apiHeaders,
          'Accept': 'application/vnd.android.package-archive,application/octet-stream,*/*',
        },
        followRedirects: true,
        maxRedirects: 6,
      ),
    );
  }

  /// Checks installed app version against the latest GitHub release.
  Future<AppUpdateCheckResult> checkForUpdate({String? overrideEndpoint}) async {
    String installedVersionRaw = '';
    String installedBuild = '';

    try {
      final pkg = await platformAdapter.getPackageVersion();
      installedVersionRaw = pkg.version;
      installedBuild = pkg.buildNumber;
    } catch (e) {
      return AppUpdateCheckResult(
        status: UpdateCheckStatus.error,
        installedVersion: 'Unknown',
        errorKind: AppUpdateErrorKind.invalidReleaseInfo,
        errorMessage: 'Unable to read installed application version: $e',
      );
    }

    final installedSemver = SemanticVersion.tryParse(
      installedVersionRaw,
      buildNumberOverride: installedBuild,
    );
    if (installedSemver == null) {
      return AppUpdateCheckResult(
        status: UpdateCheckStatus.error,
        installedVersion: installedVersionRaw,
        installedBuildNumber: installedBuild,
        errorKind: AppUpdateErrorKind.invalidReleaseInfo,
        errorMessage:
            'Installed application version "$installedVersionRaw" is not valid semantic versioning.',
      );
    }

    final isWindows = platformAdapter.isWindowsPlatform;
    final defaultEndpoint = isWindows
        ? '${AppConstants.baseUrl}${AppConstants.appUpdateLatestEndpoint}?platform=windows'
        : '${AppConstants.baseUrl}${AppConstants.appUpdateLatestEndpoint}';
    final targetUrl = overrideEndpoint ?? defaultEndpoint;

    http.Response response;
    try {
      response = await httpClient
          .get(
            Uri.parse(targetUrl),
            headers: {
              ...AppConstants.apiHeaders,
              'Accept': 'application/json',
            },
          )
          .timeout(const Duration(seconds: 15));
    } on SocketException {
      return AppUpdateCheckResult(
        status: UpdateCheckStatus.error,
        installedVersion: installedSemver.formatted,
        installedBuildNumber: installedBuild,
        errorKind: AppUpdateErrorKind.noInternet,
        errorMessage:
            'No internet connection or update server unreachable. Check your connection and try again.',
      );
    } on TimeoutException {
      return AppUpdateCheckResult(
        status: UpdateCheckStatus.error,
        installedVersion: installedSemver.formatted,
        installedBuildNumber: installedBuild,
        errorKind: AppUpdateErrorKind.noInternet,
        errorMessage:
            'Update check timed out. Please verify your internet connection and retry.',
      );
    } on http.ClientException {
      return AppUpdateCheckResult(
        status: UpdateCheckStatus.error,
        installedVersion: installedSemver.formatted,
        installedBuildNumber: installedBuild,
        errorKind: AppUpdateErrorKind.noInternet,
        errorMessage:
            'Unable to reach the update server. Check your internet connection and retry.',
      );
    } catch (e) {
      return AppUpdateCheckResult(
        status: UpdateCheckStatus.error,
        installedVersion: installedSemver.formatted,
        installedBuildNumber: installedBuild,
        errorKind: AppUpdateErrorKind.apiFailure,
        errorMessage: 'Failed to check for updates: $e',
      );
    }

    Map<String, dynamic> payload;
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Release JSON must be an object.');
      }
      payload = decoded;
    } catch (_) {
      return AppUpdateCheckResult(
        status: UpdateCheckStatus.error,
        installedVersion: installedSemver.formatted,
        installedBuildNumber: installedBuild,
        errorKind: AppUpdateErrorKind.invalidReleaseInfo,
        errorMessage: 'Received invalid update response from the server.',
      );
    }

    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        payload['success'] == false) {
      final code = payload['code']?.toString().trim() ?? '';
      final msg = payload['message']?.toString().trim() ?? '';
      return AppUpdateCheckResult(
        status: UpdateCheckStatus.error,
        installedVersion: installedSemver.formatted,
        installedBuildNumber: installedBuild,
        errorKind: _mapErrorCode(code),
        errorMessage: msg.isNotEmpty
            ? msg
            : 'Update check failed (HTTP ${response.statusCode}).',
      );
    }

    final parsedRelease = parseReleasePayload(payload, isWindows: isWindows);
    if (parsedRelease.errorKind != null || parsedRelease.release == null) {
      return AppUpdateCheckResult(
        status: UpdateCheckStatus.error,
        installedVersion: installedSemver.formatted,
        installedBuildNumber: installedBuild,
        errorKind: parsedRelease.errorKind ?? AppUpdateErrorKind.invalidReleaseInfo,
        errorMessage:
            parsedRelease.errorMessage ?? 'Invalid release information received.',
      );
    }

    final release = parsedRelease.release!;
    final comparison = installedSemver.compareTo(release.version);

    if (comparison < 0) {
      return AppUpdateCheckResult(
        status: UpdateCheckStatus.updateAvailable,
        installedVersion: installedSemver.formatted,
        installedBuildNumber: installedBuild,
        release: release,
      );
    }

    return AppUpdateCheckResult(
      status: UpdateCheckStatus.upToDate,
      installedVersion: installedSemver.formatted,
      installedBuildNumber: installedBuild,
      release: release,
      isInstalledNewer: comparison > 0,
    );
  }

  /// Parses either backend proxy response or raw GitHub Releases API JSON.
  @visibleForTesting
  static ({
    AppReleaseInfo? release,
    AppUpdateErrorKind? errorKind,
    String? errorMessage,
  }) parseReleasePayload(
    Map<String, dynamic> payload, {
    bool isWindows = false,
  }) {
    final tagName = payload['tag_name']?.toString().trim() ?? '';
    final semver = SemanticVersion.tryParse(tagName);
    if (tagName.isEmpty || semver == null) {
      return (
        release: null,
        errorKind: AppUpdateErrorKind.invalidReleaseInfo,
        errorMessage:
            'Release contains an invalid version tag: "${tagName.isEmpty ? 'empty' : tagName}".',
      );
    }

    final rawAssets = payload['assets'];
    if (rawAssets is! List || rawAssets.isEmpty) {
      return (
        release: null,
        errorKind: AppUpdateErrorKind.noApkAsset,
        errorMessage: isWindows
            ? 'No Windows installer (.exe/.msix) found in release $tagName.'
            : 'No APK asset found in release $tagName.',
      );
    }

    final candidates = <AppReleaseAsset>[];
    for (final item in rawAssets) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final name = map['name']?.toString().trim() ?? '';
      final lowerName = name.toLowerCase();
      final browserUrl = map['browser_download_url']?.toString().trim() ?? '';
      final proxyPath = map['proxy_download_path']?.toString().trim();
      final state = map['state']?.toString().trim().toLowerCase() ?? 'uploaded';
      final isSupportedAsset = isWindows
          ? (lowerName.endsWith('.exe') || lowerName.endsWith('.msix'))
          : lowerName.endsWith('.apk');
      if (!isSupportedAsset || browserUrl.isEmpty || state == 'starter') {
        continue;
      }
      final rawId = map['id'];
      final assetId = rawId is int ? rawId : int.tryParse('${rawId ?? ''}');
      final rawSize = map['size'];
      final sizeBytes = rawSize is int ? rawSize : (int.tryParse('${rawSize ?? ''}') ?? 0);

      candidates.add(
        AppReleaseAsset(
          id: assetId,
          name: name,
          sizeBytes: sizeBytes,
          browserDownloadUrl: browserUrl,
          proxyDownloadPath: (proxyPath != null && proxyPath.isNotEmpty)
              ? proxyPath
              : null,
        ),
      );
    }

    if (candidates.isEmpty) {
      return (
        release: null,
        errorKind: AppUpdateErrorKind.noApkAsset,
        errorMessage: isWindows
            ? 'No Windows installer (.exe/.msix) found in release $tagName.'
            : 'No APK asset found in release $tagName.',
      );
    }

    final nonSubterminal = candidates
        .where((a) => !a.name.toLowerCase().contains('subterminal'))
        .toList();
    final pool = nonSubterminal.isNotEmpty ? nonSubterminal : candidates;

    final AppReleaseAsset selectedAsset;
    if (isWindows) {
      selectedAsset = pool.firstWhere(
        (a) =>
            a.name.toLowerCase().endsWith('.exe') &&
            a.name.toLowerCase().contains('setup'),
        orElse: () => pool.firstWhere(
          (a) => a.name.toLowerCase().endsWith('.exe'),
          orElse: () => pool.first,
        ),
      );
    } else {
      selectedAsset = pool.first;
    }

    return (
      release: AppReleaseInfo(
        tagName: tagName,
        version: semver,
        releaseName: (payload['release_name'] ?? payload['name'] ?? tagName)
            .toString()
            .trim(),
        releaseNotes:
            (payload['release_notes'] ?? payload['body'] ?? '').toString().trim(),
        publishedAt: payload['published_at']?.toString(),
        apkAsset: selectedAsset,
      ),
      errorKind: null,
      errorMessage: null,
    );
  }

  /// Downloads the release APK locally while reporting byte progress,
  /// preventing concurrent downloads, checking storage, and launching install.
  Future<AppInstallOutcome> downloadAndInstallUpdate({
    required AppReleaseInfo release,
    required void Function(AppDownloadProgress progress) onProgress,
    void Function(String localApkPath)? onDownloaded,
  }) async {
    if (_isDownloading) {
      return const AppInstallOutcome(
        success: false,
        errorKind: AppUpdateErrorKind.downloadFailure,
        message: 'A download is already in progress.',
      );
    }

    _isDownloading = true;
    final cancelToken = CancelToken();
    _activeCancelToken = cancelToken;
    String? finalApkPath;
    String? partApkPath;

    try {
      final baseDir = await platformAdapter.getDownloadDirectory();
      final updatesDir = Directory(p.join(baseDir.path, 'app_updates'));
      if (!updatesDir.existsSync()) {
        updatesDir.createSync(recursive: true);
      }

      final safeName = release.apkAsset.name
          .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
      final lowerSafeName = safeName.toLowerCase();
      final fileName = (lowerSafeName.endsWith('.apk') ||
              lowerSafeName.endsWith('.exe') ||
              lowerSafeName.endsWith('.msix'))
          ? safeName
          : (platformAdapter.isWindowsPlatform
              ? '$safeName.exe'
              : '$safeName.apk');
      finalApkPath = p.join(updatesDir.path, fileName);
      partApkPath = '$finalApkPath.part';

      // Check device storage capacity before starting download
      final expectedBytes = release.apkAsset.sizeBytes;
      final requiredBytes = expectedBytes > 0
          ? expectedBytes + _minBufferBytes
          : _defaultRequiredBytes;
      final freeBytes =
          await platformAdapter.getAvailableStorageBytes(updatesDir.path);
      if (freeBytes != null && freeBytes < requiredBytes) {
        return AppInstallOutcome(
          success: false,
          errorKind: AppUpdateErrorKind.insufficientStorage,
          message:
              'Insufficient device storage. Need at least ${AppDownloadProgress.formatBytes(requiredBytes)} free, '
              'only ${AppDownloadProgress.formatBytes(freeBytes)} available.',
        );
      }

      // Clean up stale installers in the update directory
      for (final entity in updatesDir.listSync()) {
        if (entity is File && entity.path != finalApkPath) {
          try {
            entity.deleteSync();
          } catch (_) {}
        }
      }

      final partFile = File(partApkPath);
      if (partFile.existsSync()) {
        partFile.deleteSync();
      }
      final existingFinal = File(finalApkPath);
      if (existingFinal.existsSync()) {
        existingFinal.deleteSync();
      }

      onProgress(
        AppDownloadProgress(receivedBytes: 0, totalBytes: expectedBytes),
      );

      final resolvedUrl = release.apkAsset.resolveDownloadUrl();
      if (downloaderOverride != null) {
        await downloaderOverride!(
          url: resolvedUrl,
          savePath: partApkPath,
          cancelToken: cancelToken,
          onProgress: (received, total) {
            final effectiveTotal = total > 0 ? total : expectedBytes;
            onProgress(
              AppDownloadProgress(
                receivedBytes: received,
                totalBytes: effectiveTotal,
              ),
            );
          },
        );
      } else {
        final dio = _buildDio();
        await dio.download(
          resolvedUrl,
          partApkPath,
          cancelToken: cancelToken,
          deleteOnError: true,
          onReceiveProgress: (received, total) {
            final effectiveTotal = total > 0 ? total : expectedBytes;
            onProgress(
              AppDownloadProgress(
                receivedBytes: received,
                totalBytes: effectiveTotal,
              ),
            );
          },
        );
      }

      if (!partFile.existsSync() || partFile.lengthSync() <= 0) {
        return const AppInstallOutcome(
          success: false,
          errorKind: AppUpdateErrorKind.downloadFailure,
          message: 'Downloaded APK file is empty or corrupted.',
        );
      }

      partFile.renameSync(finalApkPath);
      onDownloaded?.call(finalApkPath);

      return await platformAdapter.installApk(finalApkPath);
    } on DioException catch (e) {
      await _cleanupFile(partApkPath);
      if (_isStorageError(e.error ?? e)) {
        return const AppInstallOutcome(
          success: false,
          errorKind: AppUpdateErrorKind.insufficientStorage,
          message:
              'Insufficient device storage while downloading the update.',
        );
      }
      if (e.type == DioExceptionType.connectionError ||
          e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.error is SocketException) {
        return const AppInstallOutcome(
          success: false,
          errorKind: AppUpdateErrorKind.noInternet,
          message:
              'Download interrupted due to network connectivity. Please check your connection and retry.',
        );
      }
      return AppInstallOutcome(
        success: false,
        errorKind: AppUpdateErrorKind.downloadFailure,
        message: 'APK download failed: ${e.message ?? e.type.name}.',
      );
    } on FileSystemException catch (e) {
      await _cleanupFile(partApkPath);
      if (_isStorageError(e)) {
        return const AppInstallOutcome(
          success: false,
          errorKind: AppUpdateErrorKind.insufficientStorage,
          message: 'Insufficient device storage while saving the update APK.',
        );
      }
      return AppInstallOutcome(
        success: false,
        errorKind: AppUpdateErrorKind.downloadFailure,
        message: 'Unable to save APK locally: ${e.message}',
      );
    } catch (e) {
      await _cleanupFile(partApkPath);
      return AppInstallOutcome(
        success: false,
        errorKind: AppUpdateErrorKind.downloadFailure,
        message: 'APK download failed: $e',
      );
    } finally {
      _isDownloading = false;
      if (identical(_activeCancelToken, cancelToken)) {
        _activeCancelToken = null;
      }
    }
  }

  /// Retries installation of a previously downloaded APK (e.g. after the user
  /// grants "Install unknown apps" permission in Android settings).
  Future<AppInstallOutcome> installExistingApk(String apkPath) async {
    return platformAdapter.installApk(apkPath);
  }

  Future<bool> canRequestPackageInstalls() async {
    return platformAdapter.canRequestPackageInstalls();
  }

  Future<bool> requestInstallPermission() async {
    return platformAdapter.requestInstallPermission();
  }

  void cancelActiveDownload() {
    if (_activeCancelToken != null && !_activeCancelToken!.isCancelled) {
      _activeCancelToken!.cancel('Cancelled');
    }
    _isDownloading = false;
  }

  @visibleForTesting
  void resetForTests() {
    cancelActiveDownload();
    httpClient = http.Client();
    dioOverride = null;
    downloaderOverride = null;
    platformAdapter = DefaultAppUpdatePlatformAdapter();
  }

  static AppUpdateErrorKind _mapErrorCode(String code) {
    switch (code) {
      case 'GITHUB_UNREACHABLE':
        return AppUpdateErrorKind.noInternet;
      case 'NO_APK_ASSET':
      case 'NO_INSTALLER_ASSET':
        return AppUpdateErrorKind.noApkAsset;
      case 'INVALID_RELEASE_INFO':
        return AppUpdateErrorKind.invalidReleaseInfo;
      case 'APK_DOWNLOAD_FAILED':
        return AppUpdateErrorKind.downloadFailure;
      default:
        return AppUpdateErrorKind.apiFailure;
    }
  }

  static bool _isStorageError(Object err) {
    if (err is FileSystemException) {
      final code = err.osError?.errorCode;
      if (code == 28 || code == 112) return true; // ENOSPC (POSIX / Windows)
      final msg = '${err.message} ${err.osError?.message ?? ''}'.toLowerCase();
      if (msg.contains('no space') || msg.contains('disk full')) return true;
    }
    final text = err.toString().toLowerCase();
    return text.contains('no space') || text.contains('enospc');
  }

  static Future<void> _cleanupFile(String? path) async {
    if (path == null) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
