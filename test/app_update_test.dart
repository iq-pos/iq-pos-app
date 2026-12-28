import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/main.dart';
import 'package:flutter_frontend/screens/app_update_screen.dart';
import 'package:flutter_frontend/services/app_update_service.dart';
import 'package:flutter_frontend/utils/semantic_version.dart';

class _FakePlatformAdapter implements AppUpdatePlatformAdapter {
  @override
  bool isWindowsPlatform = false;
  String version = '1.0.0';
  String buildNumber = '1';
  Directory tempDir;
  int? availableStorageBytes = 500 * 1024 * 1024;
  bool canInstall = true;
  bool grantOnRequest = true;
  AppInstallOutcome nextInstallOutcome = const AppInstallOutcome(success: true);

  int installCallCount = 0;
  int requestPermissionCallCount = 0;
  String? lastInstalledPath;

  _FakePlatformAdapter({required this.tempDir});

  @override
  Future<({String version, String buildNumber})> getPackageVersion() async =>
      (version: version, buildNumber: buildNumber);

  @override
  Future<Directory> getDownloadDirectory() async => tempDir;

  @override
  Future<int?> getAvailableStorageBytes(String directoryPath) async =>
      availableStorageBytes;

  @override
  Future<bool> canRequestPackageInstalls() async => canInstall;

  @override
  Future<bool> requestInstallPermission() async {
    requestPermissionCallCount++;
    if (grantOnRequest) {
      canInstall = true;
    }
    return canInstall;
  }

  @override
  Future<AppInstallOutcome> installApk(String filePath) async {
    installCallCount++;
    lastInstalledPath = filePath;
    if (!canInstall) {
      return AppInstallOutcome(
        success: false,
        errorKind: AppUpdateErrorKind.installPermissionDenied,
        message: 'Install permission not granted.',
        apkFilePath: filePath,
      );
    }
    return AppInstallOutcome(
      success: nextInstallOutcome.success,
      errorKind: nextInstallOutcome.errorKind,
      message: nextInstallOutcome.message,
      apkFilePath: filePath,
    );
  }
}

class _FakeApkDioAdapter implements HttpClientAdapter {
  final List<int> bytes;
  static const int chunkSize = 64 * 1024;
  int requestCount = 0;

  _FakeApkDioAdapter({required this.bytes});

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestCount++;
    Stream<Uint8List> chunkStream() async* {
      for (var i = 0; i < bytes.length; i += chunkSize) {
        final end = (i + chunkSize).clamp(0, bytes.length);
        yield Uint8List.fromList(bytes.sublist(i, end));
      }
    }

    return ResponseBody(
      chunkStream(),
      200,
      headers: {
        Headers.contentLengthHeader: ['${bytes.length}'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late Directory tempDir;
  late _FakePlatformAdapter adapter;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppUpdateService.instance.resetForTests();
    tempDir = Directory.systemTemp.createTempSync('pos_app_update_test_');
    adapter = _FakePlatformAdapter(tempDir: tempDir);
    AppUpdateService.instance.platformAdapter = adapter;
  });

  tearDown(() async {
    AppUpdateService.instance.resetForTests();
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('SemanticVersion comparison', () {
    test('compares major.minor.patch numerically rather than lexicographically', () {
      final v100 = SemanticVersion.tryParse('1.0.0')!;
      final v110 = SemanticVersion.tryParse('v1.1.0')!;
      final v120 = SemanticVersion.tryParse('1.2.0')!;
      final v1100 = SemanticVersion.tryParse('v1.10.0')!;

      expect(v100.isOlderThan(v110), isTrue);
      expect(v120.isOlderThan(v1100), isTrue); // numeric 10 > 2
      expect(v1100.isOlderThan(v120), isFalse);
      expect(v100.compareTo(SemanticVersion.tryParse('v1.0.0+1')!), equals(0));
    });

    test('handles prerelease precedence and rejects malformed tags', () {
      final stable = SemanticVersion.tryParse('1.0.0')!;
      final beta = SemanticVersion.tryParse('v1.0.0-beta.1')!;
      final beta2 = SemanticVersion.tryParse('v1.0.0-beta.2')!;

      expect(beta.isOlderThan(stable), isTrue);
      expect(stable.isOlderThan(beta), isFalse);
      expect(beta.isOlderThan(beta2), isTrue);

      expect(SemanticVersion.tryParse('version-1.1')?.formatted, equals('1.1.0'));
      expect(stable.isOlderThan(SemanticVersion.tryParse('version-1.1')!), isTrue);
      expect(SemanticVersion.tryParse(''), isNull);
      expect(SemanticVersion.tryParse('latest'), isNull);
      expect(SemanticVersion.tryParse('v1'), isNull);
      expect(SemanticVersion.tryParse('1.2.3.4'), isNull);
    });
  });

  group('AppUpdateService error handling and release checks', () {
    test('detects App Up-to-Date when installed == release and avoids downgrade when installed > release', () async {
      adapter.version = '1.2.0';
      AppUpdateService.instance.httpClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': true,
            'tag_name': 'v1.2.0',
            'assets': [
              {
                'id': 10,
                'name': 'iq-pos.apk',
                'size': 1024,
                'browser_download_url': 'https://example.com/iq-pos.apk',
              },
            ],
          }),
          200,
        ),
      );

      final same = await AppUpdateService.instance.checkForUpdate();
      expect(same.isUpToDate, isTrue);
      expect(same.isInstalledNewer, isFalse);

      // Installed newer than GitHub release -> must NOT downgrade
      adapter.version = '2.0.0';
      final newer = await AppUpdateService.instance.checkForUpdate();
      expect(newer.isUpToDate, isTrue);
      expect(newer.hasUpdate, isFalse);
      expect(newer.isInstalledNewer, isTrue);
    });

    test('maps offline, API failure, invalid tag, and missing APK to structured errors', () async {
      // Offline / SocketException
      AppUpdateService.instance.httpClient = MockClient(
        (_) async => throw const SocketException('Network unreachable'),
      );
      var res = await AppUpdateService.instance.checkForUpdate();
      expect(res.hasError, isTrue);
      expect(res.isUpToDate, isFalse);
      expect(res.errorKind, AppUpdateErrorKind.noInternet);

      // Server/GitHub API error (503 missing token)
      AppUpdateService.instance.httpClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': false,
            'code': 'GITHUB_AUTH_REQUIRED',
            'message': 'GITHUB_TOKEN missing',
          }),
          503,
        ),
      );
      res = await AppUpdateService.instance.checkForUpdate();
      expect(res.hasError, isTrue);
      expect(res.errorKind, AppUpdateErrorKind.apiFailure);

      // Invalid release version tag
      AppUpdateService.instance.httpClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': true,
            'tag_name': 'bad-version',
            'assets': [
              {
                'id': 1,
                'name': 'iq-pos.apk',
                'browser_download_url': 'https://example.com/iq.apk',
              },
            ],
          }),
          200,
        ),
      );
      res = await AppUpdateService.instance.checkForUpdate();
      expect(res.hasError, isTrue);
      expect(res.errorKind, AppUpdateErrorKind.invalidReleaseInfo);

      // No APK asset found
      AppUpdateService.instance.httpClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': true,
            'tag_name': 'v1.5.0',
            'assets': [
              {
                'id': 1,
                'name': 'changelog.txt',
                'browser_download_url': 'https://example.com/changelog.txt',
              },
            ],
          }),
          200,
        ),
      );
      res = await AppUpdateService.instance.checkForUpdate();
      expect(res.hasError, isTrue);
      expect(res.errorKind, AppUpdateErrorKind.noApkAsset);
    });

    test('rejects download on insufficient storage', () async {
      adapter.availableStorageBytes = 5 * 1024 * 1024; // 5 MB free
      final release = AppReleaseInfo(
        tagName: 'v1.1.0',
        version: SemanticVersion.tryParse('1.1.0')!,
        releaseName: 'v1.1.0',
        releaseNotes: '',
        apkAsset: const AppReleaseAsset(
          id: 50,
          name: 'iq-pos-v1.1.0.apk',
          sizeBytes: 30 * 1024 * 1024, // 30 MB APK + 25 MB buffer
          browserDownloadUrl: 'https://example.com/iq-pos-v1.1.0.apk',
        ),
      );

      final outcome = await AppUpdateService.instance.downloadAndInstallUpdate(
        release: release,
        onProgress: (_) {},
      );
      expect(outcome.success, isFalse);
      expect(outcome.errorKind, AppUpdateErrorKind.insufficientStorage);
      expect(adapter.installCallCount, equals(0));
    });

    test('streams APK download to local file, reports progress, blocks concurrent taps, and invokes installer', () async {
      final apkBytes = List<int>.generate(256 * 1024, (i) => i % 256);
      final dioAdapter = _FakeApkDioAdapter(bytes: apkBytes);
      AppUpdateService.instance.dioOverride = Dio()
        ..httpClientAdapter = dioAdapter;

      const fakeUrl = 'https://example.com/iq-pos-v1.1.0.apk';
      final release = AppReleaseInfo(
        tagName: 'v1.1.0',
        version: SemanticVersion.tryParse('1.1.0')!,
        releaseName: 'v1.1.0',
        releaseNotes: 'Performance improvements',
        apkAsset: const AppReleaseAsset(
          id: 77,
          name: 'iq-pos-v1.1.0.apk',
          sizeBytes: 256 * 1024,
          browserDownloadUrl: fakeUrl,
          proxyDownloadPath: fakeUrl,
        ),
      );

      final progressEvents = <AppDownloadProgress>[];
      final future1 = AppUpdateService.instance.downloadAndInstallUpdate(
        release: release,
        onProgress: progressEvents.add,
      );
      // Immediate second concurrent call must be ignored cleanly
      final future2 = AppUpdateService.instance.downloadAndInstallUpdate(
        release: release,
        onProgress: (_) {},
      );

      final results = await Future.wait([future1, future2]);
      expect(results[0].success, isTrue);
      expect(results[1].success, isFalse);
      expect(results[1].message, contains('already in progress'));
      expect(dioAdapter.requestCount, equals(1));
      expect(progressEvents, isNotEmpty);
      expect(progressEvents.any((p) => p.percentage == 50), isTrue);
      expect(progressEvents.last.percentage, equals(100));

      expect(adapter.installCallCount, equals(1));
      expect(adapter.lastInstalledPath, isNotNull);
      final savedFile = File(adapter.lastInstalledPath!);
      expect(await savedFile.exists(), isTrue);
      expect(await savedFile.length(), equals(apkBytes.length));
    });

    test('handles download failure cleanly with Dio error', () async {
      AppUpdateService.instance.dioOverride = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) => handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                message: 'HTTP 500',
              ),
            ),
          ),
        );

      final release = AppReleaseInfo(
        tagName: 'v1.1.0',
        version: SemanticVersion.tryParse('1.1.0')!,
        releaseName: 'v1.1.0',
        releaseNotes: '',
        apkAsset: const AppReleaseAsset(
          id: 88,
          name: 'iq-pos.apk',
          sizeBytes: 1024,
          browserDownloadUrl: 'https://example.com/iq-pos.apk',
        ),
      );

      final outcome = await AppUpdateService.instance.downloadAndInstallUpdate(
        release: release,
        onProgress: (_) {},
      );
      expect(outcome.success, isFalse);
      expect(outcome.errorKind, AppUpdateErrorKind.downloadFailure);
    });

    test('surfaces APK installation failure when platform installer fails', () async {
      final apkBytes = List<int>.generate(16 * 1024, (i) => i % 256);
      AppUpdateService.instance.dioOverride = Dio()
        ..httpClientAdapter = _FakeApkDioAdapter(bytes: apkBytes);

      adapter.nextInstallOutcome = const AppInstallOutcome(
        success: false,
        errorKind: AppUpdateErrorKind.installFailure,
        message: 'Corrupt package installer failure.',
      );

      const url = 'https://example.com/iq-pos.apk';
      final release = AppReleaseInfo(
        tagName: 'v1.1.0',
        version: SemanticVersion.tryParse('1.1.0')!,
        releaseName: 'v1.1.0',
        releaseNotes: '',
        apkAsset: AppReleaseAsset(
          id: 99,
          name: 'iq-pos.apk',
          sizeBytes: apkBytes.length,
          browserDownloadUrl: url,
          proxyDownloadPath: url,
        ),
      );

      final outcome = await AppUpdateService.instance.downloadAndInstallUpdate(
        release: release,
        onProgress: (_) {},
      );
      expect(outcome.success, isFalse);
      expect(outcome.errorKind, AppUpdateErrorKind.installFailure);
    });

    test('checks ?platform=windows and downloads Windows .exe setup installer', () async {
      adapter.isWindowsPlatform = true;
      adapter.version = '1.0.0';
      Uri? requestedUri;
      AppUpdateService.instance.httpClient = MockClient((req) async {
        requestedUri = req.url;
        return http.Response(
          jsonEncode({
            'success': true,
            'platform': 'windows',
            'tag_name': 'v1.2.0',
            'assets': [
              {
                'id': 10,
                'name': 'iq-pos-v1.2.0.apk',
                'size': 1024,
                'browser_download_url': 'https://example.com/iq-pos-v1.2.0.apk',
              },
              {
                'id': 11,
                'name': 'iq-pos-windows-v1.2.0.zip',
                'size': 2048,
                'browser_download_url': 'https://example.com/iq-pos-windows-v1.2.0.zip',
              },
              {
                'id': 12,
                'name': 'iq-pos-windows-setup-v1.2.0.exe',
                'size': 4096,
                'browser_download_url': 'https://example.com/iq-pos-windows-setup-v1.2.0.exe',
                'proxy_download_path': 'https://example.com/iq-pos-windows-setup-v1.2.0.exe',
              },
            ],
          }),
          200,
        );
      });

      final check = await AppUpdateService.instance.checkForUpdate();
      expect(requestedUri?.queryParameters['platform'], equals('windows'));
      expect(check.hasUpdate, isTrue);
      expect(check.release?.apkAsset.name, equals('iq-pos-windows-setup-v1.2.0.exe'));

      final exeBytes = List<int>.generate(4096, (i) => i % 256);
      AppUpdateService.instance.dioOverride = Dio()
        ..httpClientAdapter = _FakeApkDioAdapter(bytes: exeBytes);

      final outcome = await AppUpdateService.instance.downloadAndInstallUpdate(
        release: check.release!,
        onProgress: (_) {},
      );
      expect(outcome.success, isTrue);
      expect(adapter.lastInstalledPath, endsWith('iq-pos-windows-setup-v1.2.0.exe'));
      expect(File(adapter.lastInstalledPath!).existsSync(), isTrue);
    });
  });

  group('AppUpdateScreen UI & startup flow widget tests', () {
    testWidgets('Up-to-Date state shows installed version, Continue button, and navigates to POS flow', (tester) async {
      adapter.version = '1.0.0';
      AppUpdateService.instance.httpClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': true,
            'tag_name': 'v1.0.0',
            'assets': [
              {
                'id': 1,
                'name': 'iq-pos.apk',
                'size': 2048,
                'browser_download_url': 'https://example.com/iq-pos.apk',
              },
            ],
          }),
          200,
        ),
      );

      await tester.pumpWidget(
        POSApp(
          initialRoute: '/update-check',
          onResolveNextRoute: () async => '/login',
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('App Up-to-Date'), findsOneWidget);
      expect(find.text('v1.0.0'), findsOneWidget);
      expect(
        find.text('You are using the latest version of the application.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('update_continue_btn')));
      await tester.pumpAndSettle();

      // Navigated to LoginScreen cleanly
      expect(find.text('Welcome Back'), findsOneWidget);
    });

    testWidgets('Update Available -> Update Now -> Downloading progress -> Permission retry -> Install APK', (tester) async {
      final apkBytes = List<int>.generate(128 * 1024, (i) => i % 256);
      final chunkGate = Completer<void>();
      AppUpdateService.instance.downloaderOverride = ({
        required String url,
        required String savePath,
        required CancelToken cancelToken,
        required void Function(int received, int total) onProgress,
      }) async {
        onProgress(apkBytes.length ~/ 2, apkBytes.length);
        await chunkGate.future;
        File(savePath).writeAsBytesSync(apkBytes);
        onProgress(apkBytes.length, apkBytes.length);
      };

      adapter.version = '1.0.0';
      adapter.canInstall = false;
      adapter.grantOnRequest = false;

      const downloadUrl = 'https://example.com/iq-pos-v1.1.0.apk';
      AppUpdateService.instance.httpClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': true,
            'tag_name': 'v1.1.0',
            'release_notes': 'Faster checkout & receipts',
            'assets': [
              {
                'id': 91,
                'name': 'iq-pos-v1.1.0.apk',
                'size': apkBytes.length,
                'browser_download_url': downloadUrl,
                'proxy_download_path': downloadUrl,
              },
            ],
          }),
          200,
        ),
      );

      tester.view.physicalSize = const Size(412, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        const MaterialApp(home: AppUpdateScreen(resolvedNextRoute: '/login')),
      );
      await tester.pumpAndSettle();

      expect(find.text('New Update Available!'), findsOneWidget);
      expect(find.text('v1.0.0'), findsOneWidget);
      expect(find.text('v1.1.0'), findsOneWidget);
      expect(
        find.text(
          'A new version of the application is available. Update now to get the latest features and improvements.',
        ),
        findsOneWidget,
      );

      // Trigger download and verify active Downloading UI + 50% progress
      await tester.tap(find.byKey(const Key('update_now_btn')));
      await tester.pump();

      expect(find.text('Downloading Update...'), findsOneWidget);
      expect(find.byKey(const Key('download_progress_indicator')), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);

      chunkGate.complete();
      await tester.pumpAndSettle();

      // Permission denied state surfaces cleanly with Grant Install Permission + Retry
      expect(find.text('Install Permission Required'), findsOneWidget);
      expect(find.byKey(const Key('update_grant_permission_btn')), findsOneWidget);

      // User grants permission and retries installation (reuses saved APK)
      adapter.grantOnRequest = true;
      await tester.tap(find.byKey(const Key('update_grant_permission_btn')));
      await tester.pumpAndSettle();

      expect(adapter.requestPermissionCallCount, equals(1));
      expect(adapter.installCallCount, equals(2));
      expect(find.text('Install Update'), findsOneWidget);
      expect(find.text('Open Installer Again'), findsOneWidget);
    });

    testWidgets('Auto-retries APK installation on app resume after permission is granted in Settings', (tester) async {
      final apkBytes = List<int>.generate(64 * 1024, (i) => i % 256);
      AppUpdateService.instance.downloaderOverride = ({
        required String url,
        required String savePath,
        required CancelToken cancelToken,
        required void Function(int received, int total) onProgress,
      }) async {
        File(savePath).writeAsBytesSync(apkBytes);
        onProgress(apkBytes.length, apkBytes.length);
      };

      adapter.version = '1.0.0';
      adapter.canInstall = false;
      adapter.grantOnRequest = false;

      const downloadUrl = 'https://example.com/iq-pos-v1.1.0.apk';
      AppUpdateService.instance.httpClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': true,
            'tag_name': 'version-1.1',
            'assets': [
              {
                'id': 91,
                'name': 'app-release.apk',
                'size': apkBytes.length,
                'browser_download_url': downloadUrl,
                'proxy_download_path': downloadUrl,
              },
            ],
          }),
          200,
        ),
      );

      await tester.pumpWidget(
        const MaterialApp(home: AppUpdateScreen(resolvedNextRoute: '/login')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('update_now_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Install Permission Required'), findsOneWidget);

      // User leaves app to enable "Install unknown apps" and returns cleanly
      adapter.canInstall = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(adapter.installCallCount, equals(2));
      expect(find.text('Install Update'), findsOneWidget);
    });

    testWidgets('Error state never shows App Up-to-Date, retries cleanly, and allows safe fallback Continue', (tester) async {
      var fail = true;
      adapter.version = '1.0.0';
      AppUpdateService.instance.httpClient = MockClient((_) async {
        if (fail) {
          throw const SocketException('Offline');
        }
        return http.Response(
          jsonEncode({
            'success': true,
            'tag_name': 'v1.0.0',
            'assets': [
              {
                'id': 1,
                'name': 'iq-pos.apk',
                'browser_download_url': 'https://example.com/iq-pos.apk',
              },
            ],
          }),
          200,
        );
      });

      String? navigatedTo;
      await tester.pumpWidget(
        MaterialApp(
          home: AppUpdateScreen(
            resolvedNextRoute: '/user-selection',
            onNavigateNext: (route) => navigatedTo = route,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('App Up-to-Date'), findsNothing);
      expect(find.text('No Internet Connection'), findsOneWidget);
      expect(find.byKey(const Key('update_retry_btn')), findsOneWidget);
      expect(find.byKey(const Key('update_skip_continue_btn')), findsOneWidget);

      // Retry succeeds when connection returns
      fail = false;
      await tester.tap(find.byKey(const Key('update_retry_btn')));
      await tester.pumpAndSettle();

      expect(find.text('App Up-to-Date'), findsOneWidget);
      await tester.tap(find.byKey(const Key('update_continue_btn')));
      await tester.pumpAndSettle();
      expect(navigatedTo, equals('/user-selection'));
    });

    testWidgets('Update Available state renders Continue to app button below Update Now and navigates to POS flow', (tester) async {
      adapter.version = '1.0.0';
      AppUpdateService.instance.httpClient = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'success': true,
            'tag_name': 'v1.1.0',
            'assets': [
              {
                'id': 91,
                'name': 'iq-pos-v1.1.0.apk',
                'size': 2048,
                'browser_download_url': 'https://example.com/iq-pos-v1.1.0.apk',
              },
            ],
          }),
          200,
        ),
      );

      String? navigatedTo;
      await tester.pumpWidget(
        MaterialApp(
          home: AppUpdateScreen(
            resolvedNextRoute: '/login',
            onNavigateNext: (route) => navigatedTo = route,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('New Update Available!'), findsOneWidget);
      final updateNowFinder = find.byKey(const Key('update_now_btn'));
      final continueFinder = find.byKey(const Key('update_available_continue_btn'));
      expect(updateNowFinder, findsOneWidget);
      expect(continueFinder, findsOneWidget);
      expect(
        find.descendant(of: continueFinder, matching: find.text('Continue to app')),
        findsOneWidget,
      );

      final updateNowRect = tester.getRect(updateNowFinder);
      final continueRect = tester.getRect(continueFinder);
      expect(continueRect.top, greaterThanOrEqualTo(updateNowRect.bottom));

      await tester.tap(continueFinder);
      await tester.pumpAndSettle();

      expect(navigatedTo, equals('/login'));
    });
  });
}
