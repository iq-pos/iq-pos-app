@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_frontend/data/product_cache.dart';
import 'package:flutter_frontend/data/product_repository.dart';
import 'package:flutter_frontend/models/business_module_config.dart';
import 'package:flutter_frontend/models/terminal_model.dart';
import 'package:flutter_frontend/models/user_model.dart';
import 'package:flutter_frontend/screens/main_screen.dart';
import 'package:flutter_frontend/screens/pdf_viewer_screen.dart';
import 'package:flutter_frontend/screens/reports_screen.dart';
import 'package:flutter_frontend/services/business_module_service.dart';
import 'package:flutter_frontend/services/export_storage.dart';
import 'package:flutter_frontend/services/notification_center.dart';
import 'package:flutter_frontend/services/notification_sound.dart';
import 'package:flutter_frontend/services/report_service.dart';
import 'package:flutter_frontend/services/settings_service.dart';
import 'package:flutter_frontend/services/socket_service.dart';
import 'package:flutter_frontend/services/terminal_service.dart';
import 'package:flutter_frontend/services/today_report_background_service.dart';
import 'package:flutter_frontend/services/today_report_storage.dart';

Map<String, dynamic> _sampleSummaryPayload({
  double grossSales = 1234.50,
  double totalCollection = 1300.00,
  String? shiftNumber,
}) {
  return {
    'shift_number': shiftNumber ?? 'SHIFT-BG',
    'opened_at': '2026-01-01 09:00:00',
    'closed_at': '2026-01-15 23:00:00',
    'cashier': 'admin',
    'is_todays_report': true,
    'order_count': 42,
    'cash_sales': totalCollection,
    'card_sales': 0.0,
    'upi_sales': 0.0,
    'other_sales': 0.0,
    'other_payment_methods': const [],
    'credits': 0.0,
    'total_credits_sales': 0.0,
    'cash_refunds': 0.0,
    'non_cash_refunds': 0.0,
    'total_refunds': 0.0,
    'gross_sales': grossSales,
    'net_sales': grossSales,
    'gst': 65.50,
    'discount': 0.0,
    'total_collection': totalCollection,
    'z_report_revenue': {
      'gross_sales': grossSales,
      'discount': 0.0,
      'coupons': 0.0,
      'gst': 65.50,
      'net_sales': grossSales,
      'total_collection': totalCollection,
      'tax_breakdown': [
        {'tax_name': 'GST 5%', 'tax_rate': 5.0, 'tax_amount': 65.50},
      ],
      'coupon_breakdown': {
        'discount_items': const [],
        'total_coupon_discount': 0.0,
        'promo_code_items': const [],
        'total_coupon_promo_code': 0.0,
        'voucher_items': const [],
        'total_coupon_voucher': 0.0,
        'total_coupons': 0.0,
      },
    },
    'expected_cash': totalCollection,
    'actual_cash': totalCollection,
    'discrepancy': 0.0,
  };
}

Map<String, dynamic> _sampleTodayEndpointPayload({double grossSales = 500.0}) {
  final today = ReportService.formatLocalDate(DateTime.now());
  return {
    'success': true,
    'date': today,
    'summary': _sampleSummaryPayload(
      grossSales: grossSales,
      totalCollection: grossSales + 65.50,
      shiftNumber: 'TODAY-$today',
    ),
  };
}

Future<void> _pumpFrames(WidgetTester tester, {int count = 12}) async {
  for (var i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _tapAndFlushIo(
  WidgetTester tester,
  Finder finder, {
  bool Function()? until,
}) async {
  await tester.tap(finder);
  await _pumpFrames(tester, count: 4);
  for (var i = 0; i < 80; i++) {
    if (until != null && until()) break;
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
    await tester.pump(const Duration(milliseconds: 30));
    if (until == null && i >= 12) break;
  }
  await _pumpFrames(tester, count: 4);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late ByteData fallbackFontData;
  late ByteData mockedManifestBin;
  late String mockedManifestJson;
  final mockedFontAssetKeys = <String>{};

  late Directory tempRoot;
  late http.Client originalReportClient;
  late http.Client originalBgClient;
  late Duration originalPollInterval;

  setUpAll(() async {
    ByteData? loadUnitTestAssetFromDisk(String key) {
      final f = File(p.join(Directory.current.path, 'build', 'unit_test_assets', key));
      if (!f.existsSync()) return null;
      return ByteData.sublistView(f.readAsBytesSync());
    }

    ByteData? loadRobotoFromFlutterSdk() {
      Directory? dir = File(Platform.resolvedExecutable).parent;
      for (var i = 0; i < 8 && dir != null; i++) {
        final candidate = File(p.join(
          dir.path,
          'artifacts',
          'material_fonts',
          'roboto-regular.ttf',
        ));
        if (candidate.existsSync()) {
          return ByteData.sublistView(candidate.readAsBytesSync());
        }
        final cacheCandidate = File(p.join(
          dir.path,
          'bin',
          'cache',
          'artifacts',
          'material_fonts',
          'roboto-regular.ttf',
        ));
        if (cacheCandidate.existsSync()) {
          return ByteData.sublistView(cacheCandidate.readAsBytesSync());
        }
        dir = dir.parent;
      }
      const fallbackPath = r'C:\flutter\bin\cache\artifacts\material_fonts\roboto-regular.ttf';
      final f = File(fallbackPath);
      if (f.existsSync()) {
        return ByteData.sublistView(f.readAsBytesSync());
      }
      return null;
    }

    fallbackFontData = loadRobotoFromFlutterSdk() ??
        loadUnitTestAssetFromDisk('fonts/MaterialIcons-Regular.otf') ??
        await rootBundle.load('fonts/MaterialIcons-Regular.otf');

    final existingBin = loadUnitTestAssetFromDisk('AssetManifest.bin') ??
        await rootBundle.load('AssetManifest.bin');
    final decodedManifest =
        (const StandardMessageCodec().decodeMessage(existingBin) as Map<Object?, Object?>?) ??
            <Object?, Object?>{};
    final manifestMap = <Object?, Object?>{...decodedManifest};

    const weights = [
      'Thin',
      'ExtraLight',
      'Light',
      'Regular',
      'Medium',
      'SemiBold',
      'Bold',
      'ExtraBold',
      'Black',
    ];
    for (final family in const ['Inter', 'RobotoMono', 'Roboto Mono']) {
      for (final w in weights) {
        for (final suffix in const ['', 'Italic']) {
          final part = suffix.isEmpty ? w : (w == 'Regular' ? 'Italic' : '$w$suffix');
          final assetKey = 'assets/google_fonts/$family-$part.ttf';
          mockedFontAssetKeys.add(assetKey);
          manifestMap[assetKey] = <Object?>[
            <Object?, Object?>{'asset': assetKey},
          ];
        }
      }
    }

    mockedManifestBin = const StandardMessageCodec().encodeMessage(manifestMap)!;
    mockedManifestJson = jsonEncode({
      for (final entry in manifestMap.entries)
        entry.key.toString(): [entry.key.toString()],
    });

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler('flutter/assets', (ByteData? message) async {
      if (message == null) return null;
      final key = utf8.decode(
        message.buffer.asUint8List(message.offsetInBytes, message.lengthInBytes),
      );
      if (key == 'AssetManifest.bin') {
        return ByteData.sublistView(mockedManifestBin.buffer.asUint8List(
          mockedManifestBin.offsetInBytes,
          mockedManifestBin.lengthInBytes,
        ));
      }
      if (key == 'AssetManifest.json') {
        return ByteData.sublistView(Uint8List.fromList(utf8.encode(mockedManifestJson)));
      }
      if (mockedFontAssetKeys.contains(key)) {
        return ByteData.sublistView(fallbackFontData.buffer.asUint8List(
          fallbackFontData.offsetInBytes,
          fallbackFontData.lengthInBytes,
        ));
      }
      return loadUnitTestAssetFromDisk(key);
    });

    for (final channelName in const [
      'xyz.luan/audioplayers.global',
      'xyz.luan/audioplayers',
    ]) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(channelName), (call) async {
        return null;
      });
    }
  });

  setUp(() async {
    tempRoot = Directory.systemTemp.createTempSync('pos_today_bg_test_');
    ExportStorage.rootOverride = tempRoot.path;

    originalReportClient = ReportService.instance.client;
    originalBgClient = TodayReportBackgroundService.instance.client;
    originalPollInterval = TodayReportBackgroundService.instance.pollInterval;
    TodayReportBackgroundService.instance.reset(notify: false);

    SettingsService.setMockSqliteDb(null);
    ProductRepository.instance.cache = InMemoryProductCache();
    const mockUser = UserModel(
      id: 1,
      businessId: '001',
      username: 'admin',
      email: 'admin@pos.com',
      role: 'Admin',
    );
    SharedPreferences.setMockInitialValues({
      SettingsService.prefGridColumnsKey: 4,
      SettingsService.prefTaxKey: 5.0,
      'auth_user': mockUser.toJsonString(),
      'auth_token': 'mock_token',
    });

    BusinessModuleService.instance.setMockConfig(
      BusinessModuleConfig(
        businessId: '001',
        moduleDineIn: true,
        moduleQuickSale: true,
        modulePrinters: true,
        moduleBarcode: true,
        updatedAt: DateTime.now(),
      ),
    );
    await TerminalService.instance.selectTerminal(
      const TerminalModel(
        id: 1,
        businessId: '001',
        terminalName: 'Counter 1',
        terminalCode: 'T-01',
        terminalType: TerminalModel.typePrimary,
        status: 'Active',
      ),
    );

    NotificationSound.instance.playOverride = null;
    NotificationCenter.instance.stop();
    NotificationCenter.instance.clear();
  });

  tearDown(() {
    ReportService.instance.client = originalReportClient;
    TodayReportBackgroundService.instance.client = originalBgClient;
    TodayReportBackgroundService.instance.pollInterval = originalPollInterval;
    TodayReportBackgroundService.instance.reset(notify: false);
    BusinessModuleService.instance.resetToDefault();
    NotificationSound.instance.playOverride = null;
    NotificationCenter.instance.stop();
    NotificationCenter.instance.clear();
    ExportStorage.rootOverride = null;
    try {
      tempRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Smart Ordering Notification Sound & NotificationCenter', () {
    test('plays notification sound for Smart Ordering orders and keeps Sub-Terminal sound active', () async {
      var soundCount = 0;
      NotificationSound.instance.playOverride = () async {
        soundCount += 1;
      };
      await NotificationCenter.instance.start();

      // 1. Standard Smart Ordering order event
      SocketService.instance.emitOrderCreatedForTest(
        OrderEvent(
          orderId: 501,
          orderNumber: 'ORD-SO-501',
          terminalId: null,
          terminalName: '',
          terminalType: 'SmartOrdering',
          orderSource: 'Smart Ordering',
          orderType: 'DineIn',
          orderStatus: 'Pending',
          tableId: 4,
          tableName: 'Table 4',
          customerName: 'Alice',
          username: 'Smart Ordering',
          itemCount: 3,
          grandTotal: 450.0,
          receivedAt: DateTime.now(),
        ),
      );
      await Future<void>.delayed(Duration.zero);

      expect(soundCount, 1);
      expect(NotificationCenter.instance.items.length, 1);
      expect(NotificationCenter.instance.items.first.terminalName, 'Smart Ordering');
      expect(NotificationCenter.instance.unreadCount, 1);

      // 2. Underscore / mixed-case Smart Ordering event
      SocketService.instance.emitOrderCreatedForTest(
        OrderEvent(
          orderId: 502,
          orderNumber: 'ORD-SO-502',
          terminalId: null,
          terminalName: 'Smart Ordering',
          terminalType: 'smart_ordering',
          orderSource: 'smart_ordering',
          orderType: 'Takeaway',
          orderStatus: 'Preparing',
          tableId: null,
          tableName: null,
          customerName: 'Bob',
          username: null,
          itemCount: 1,
          grandTotal: 150.0,
          receivedAt: DateTime.now(),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(soundCount, 2);

      // 3. Cancelled Smart Ordering order should NOT play new order sound
      SocketService.instance.emitOrderCreatedForTest(
        OrderEvent(
          orderId: 503,
          orderNumber: 'ORD-SO-503',
          terminalId: null,
          terminalName: 'Smart Ordering',
          terminalType: 'SmartOrdering',
          orderSource: 'Smart Ordering',
          orderType: 'DineIn',
          orderStatus: 'Cancelled',
          tableId: 4,
          tableName: 'Table 4',
          customerName: null,
          username: null,
          itemCount: 1,
          grandTotal: 100.0,
          receivedAt: DateTime.now(),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(soundCount, 2);

      // 4. Regular Primary terminal event must NOT trigger sound
      SocketService.instance.emitOrderCreatedForTest(
        OrderEvent(
          orderId: 504,
          orderNumber: 'ORD-PRI-504',
          terminalId: 1,
          terminalName: 'Counter 1',
          terminalType: 'Primary',
          orderSource: 'POS',
          orderType: 'QuickSale',
          orderStatus: 'Completed',
          tableId: null,
          tableName: null,
          customerName: null,
          username: 'admin',
          itemCount: 1,
          grandTotal: 200.0,
          receivedAt: DateTime.now(),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(soundCount, 2);

      // 5. Sub-Terminal event continues to trigger notification sound
      SocketService.instance.emitOrderCreatedForTest(
        OrderEvent(
          orderId: 505,
          orderNumber: 'ORD-SUB-505',
          terminalId: 2,
          terminalName: 'Tablet 1',
          terminalType: 'Sub',
          orderSource: 'POS',
          orderType: 'DineIn',
          orderStatus: 'Pending',
          tableId: 2,
          tableName: 'T2',
          customerName: null,
          username: 'waiter',
          itemCount: 2,
          grandTotal: 320.0,
          receivedAt: DateTime.now(),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(soundCount, 3);
      expect(NotificationCenter.instance.unreadCount, 3);
    });
  });

  group('TodayReportStorage Local Persistence Rules', () {
    test(
      'stores PDFs in IQ POS/Reports, lists newest first across 4 categories (preserving legacy PDFs), and selectively deletes DataJson temp JSONs',
      () async {
        final reportsDir =
            await TodayReportStorage.instance.resolveReportsDirectory();
        final dataJsonDir =
            await TodayReportStorage.instance.resolveDataJsonDirectory();
        expect(reportsDir.existsSync(), isFalse);
        expect(dataJsonDir.existsSync(), isFalse);

        final todayOlder = await TodayReportStorage.instance.saveGeneratedReport(
          reportType: PosReportType.today,
          jobId: 9,
          startDate: '2026-01-01',
          endDate: '2026-01-12',
          pdfBytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0]),
          data: {
            'summary': _sampleSummaryPayload(
              grossSales: 900.0,
              totalCollection: 950.0,
            ),
          },
          timestamp: DateTime(2026, 2, 1, 9, 0, 0),
        );

        final todaySaved = await TodayReportStorage.instance.saveGeneratedReport(
          reportType: PosReportType.today,
          jobId: 10,
          startDate: '2026-01-01',
          endDate: '2026-01-15',
          pdfBytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 1]),
          data: {
            'summary': _sampleSummaryPayload(
              grossSales: 1111.0,
              totalCollection: 1200.0,
            ),
          },
          timestamp: DateTime(2026, 2, 1, 10, 0, 0),
        );

        final productSaved =
            await TodayReportStorage.instance.saveGeneratedReport(
          reportType: PosReportType.products,
          jobId: 11,
          startDate: '2026-01-01',
          endDate: '2026-01-20',
          pdfBytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 2]),
          data: {
            'date': '2026-01-01 to 2026-01-20',
            'categories': [
              {
                'category_name': 'Beverages',
                'products': [
                  {
                    'product_name': 'Espresso',
                    'gross_qty': 10,
                    'net_qty': 10,
                    'gross_sales': 500.0,
                    'net_sales': 500.0,
                  },
                ],
                'total_qty': 10,
                'total_sales': 500.0,
              },
            ],
            'summary': {'gross_sales': 500.0, 'net_sales': 500.0},
          },
          timestamp: DateTime(2026, 2, 1, 10, 5, 0),
        );

        expect(reportsDir.existsSync(), isTrue);
        expect(dataJsonDir.existsSync(), isTrue);
        expect(
          reportsDir.path,
          p.join(tempRoot.path, 'IQ POS', 'Reports'),
        );
        expect(
          dataJsonDir.path,
          p.join(tempRoot.path, 'IQ POS', 'DataJson'),
        );

        // No Latest_Report_Data.json created anywhere
        expect(
          File(p.join(reportsDir.path, 'Latest_Report_Data.json')).existsSync(),
          isFalse,
        );
        expect(
          File(p.join(dataJsonDir.path, 'Latest_Report_Data.json')).existsSync(),
          isFalse,
        );

        // Timestamped filenames match report types
        expect(
          todaySaved.pdfFileName,
          'Todays_Report_2026-01-01_to_2026-01-15_2026-02-01_10-00-00.pdf',
        );
        expect(
          todaySaved.jsonFileName,
          'Todays_Report_2026-01-01_to_2026-01-15_2026-02-01_10-00-00.json',
        );
        expect(
          productSaved.pdfFileName,
          'Product_Report_2026-01-01_to_2026-01-20_2026-02-01_10-05-00.pdf',
        );
        expect(
          productSaved.jsonFileName,
          'Product_Report_2026-01-01_to_2026-01-20_2026-02-01_10-05-00.json',
        );

        expect(File(todayOlder.pdfPath).existsSync(), isTrue);
        expect(File(todaySaved.pdfPath).existsSync(), isTrue);
        expect(File(todaySaved.jsonPath).existsSync(), isTrue);
        expect(File(productSaved.pdfPath).existsSync(), isTrue);
        expect(File(productSaved.jsonPath).existsSync(), isTrue);

        // listSavedPdfReports returns all PDFs newest first
        final savedPdfs = await TodayReportStorage.instance.listSavedPdfReports();
        expect(savedPdfs.length, 3);
        expect(savedPdfs[0].fileName, productSaved.pdfFileName);
        expect(savedPdfs[1].fileName, todaySaved.pdfFileName);
        expect(savedPdfs[2].fileName, todayOlder.pdfFileName);
        expect(savedPdfs[1].dateRangeLabel, '2026-01-01 to 2026-01-15');

        final pending = await TodayReportStorage.instance.listPendingJsonReports();
        expect(pending.length, 3);

        final loadedProduct =
            await TodayReportStorage.instance.readReportData(productSaved.jsonPath);
        expect(loadedProduct, isNotNull);
        expect(loadedProduct!.reportType, PosReportType.products);
        expect(loadedProduct.categories.length, 1);

        // Delete ONLY todaySaved JSON -> productSaved JSON & BOTH PDFs remain untouched
        final deleted = await TodayReportStorage.instance
            .deleteTempJsonFile(todaySaved.jsonPath);
        expect(deleted, isTrue);
        expect(File(todaySaved.jsonPath).existsSync(), isFalse);
        expect(File(productSaved.jsonPath).existsSync(), isTrue);
        expect(File(todaySaved.pdfPath).existsSync(), isTrue);
        expect(File(productSaved.pdfPath).existsSync(), isTrue);
      },
    );
  });

  group('Multi-Report Background Generation Lifecycle (UI + E2E State)', () {
    testWidgets(
      'supports all 4 report types without locking, static View Report PDF browser across 4 categories, no immediate View PDF buttons, per-report JSON cleanup after view, and download retry',
      (tester) async {
        tester.view.devicePixelRatio = 1.0;
        tester.view.physicalSize = const Size(1600, 1000);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        TodayReportBackgroundService.instance.pollInterval =
            const Duration(seconds: 60);

        final recordedRequests = <String>[];
        final generatedBodies = <Map<String, dynamic>>[];
        var nextJobId = 100;
        final jobStatuses = <int, String>{};
        final jobProgress = <int, int>{};
        final jobMeta = <int, ({String type, String start, String end})>{};
        final failDownloadJobIds = <int>{};
        var downloadCallsForJob = <int, int>{};

        final mockHttp = MockClient((req) async {
          recordedRequests.add('${req.method} ${req.url.path}');
          if (req.url.path == '/api/reports/today') {
            return http.Response(jsonEncode(_sampleTodayEndpointPayload()), 200);
          }
          if (req.url.path == '/api/reports/products') {
            return http.Response(
              jsonEncode({
                'success': true,
                'date': ReportService.formatLocalDate(DateTime.now()),
                'categories': const [],
                'summary': const {'gross_sales': 10.0, 'net_sales': 10.0},
              }),
              200,
            );
          }
          if (req.url.path == '/api/reports/category') {
            return http.Response(
              jsonEncode({
                'success': true,
                'date': ReportService.formatLocalDate(DateTime.now()),
                'categories': const [],
                'summary': const {'gross_sales': 20.0, 'net_sales': 20.0},
              }),
              200,
            );
          }
          if (req.url.path == '/api/reports/hourly') {
            return http.Response(
              jsonEncode({
                'success': true,
                'date': ReportService.formatLocalDate(DateTime.now()),
                'hours': const [],
                'summary': const {'gross_sales': 30.0, 'net_sales': 30.0},
              }),
              200,
            );
          }
          if (req.url.path == '/api/terminals') {
            return http.Response(
              jsonEncode({'success': true, 'terminals': const []}),
              200,
            );
          }
          if (req.method == 'POST' &&
              req.url.path == '/api/reports/today/generate') {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            generatedBodies.add(body);
            nextJobId += 1;
            final rType = (body['report_type'] ?? 'today').toString();
            final sDate = (body['startDate'] ?? '2026-01-01').toString();
            final eDate = (body['endDate'] ?? '2026-01-15').toString();
            jobMeta[nextJobId] = (type: rType, start: sDate, end: eDate);
            jobStatuses[nextJobId] = jobStatuses[nextJobId] ?? 'Processing';
            jobProgress[nextJobId] = jobProgress[nextJobId] ?? 25;
            return http.Response(
              jsonEncode({
                'success': true,
                'job': {
                  'id': nextJobId,
                  'report_type': rType,
                  'status': jobStatuses[nextJobId],
                  'progress': jobProgress[nextJobId],
                },
              }),
              202,
            );
          }

          final statusMatch =
              RegExp(r'^/api/reports/today/generated/(\d+)$').firstMatch(req.url.path);
          if (req.method == 'GET' && statusMatch != null) {
            final jid = int.parse(statusMatch.group(1)!);
            return http.Response(
              jsonEncode({
                'success': true,
                'job': {
                  'id': jid,
                  'status': jobStatuses[jid] ?? 'Processing',
                  'progress': jobProgress[jid] ?? 50,
                },
              }),
              200,
            );
          }

          final dlMatch =
              RegExp(r'^/api/reports/today/generated/(\d+)/download$')
                  .firstMatch(req.url.path);
          if (req.method == 'GET' && dlMatch != null) {
            final jid = int.parse(dlMatch.group(1)!);
            downloadCallsForJob[jid] = (downloadCallsForJob[jid] ?? 0) + 1;
            if (failDownloadJobIds.contains(jid)) {
              failDownloadJobIds.remove(jid);
              return http.Response('Server Error', 500);
            }
            return http.Response.bytes([0x25, 0x50, 0x44, 0x46, jid % 127], 200);
          }

          final dataMatch =
              RegExp(r'^/api/reports/today/generated/(\d+)/data$')
                  .firstMatch(req.url.path);
          if (req.method == 'GET' && dataMatch != null) {
            final jid = int.parse(dataMatch.group(1)!);
            final meta = jobMeta[jid] ??
                (type: 'today', start: '2026-01-01', end: '2026-01-15');
            Map<String, dynamic> innerData;
            switch (meta.type) {
              case 'products':
                innerData = {
                  'date': '${meta.start} to ${meta.end}',
                  'categories': [
                    {
                      'category_name': 'Hot Drinks',
                      'products': [
                        {
                          'product_name': 'Latte Special BG-$jid',
                          'gross_qty': 12,
                          'net_qty': 12,
                          'gross_sales': 2400.0,
                          'net_sales': 2400.0,
                        },
                      ],
                      'total_qty': 12,
                      'total_sales': 2400.0,
                    },
                  ],
                  'summary': {
                    'total_products': 1,
                    'total_qty': 12,
                    'gross_sales': 2400.0,
                    'net_sales': 2400.0,
                    'total_collection': 2520.0,
                  },
                };
              case 'category':
                innerData = {
                  'date': '${meta.start} to ${meta.end}',
                  'categories': [
                    {
                      'category_name': 'Bakery',
                      'products': [
                        {
                          'product_name': 'Croissant BG-$jid',
                          'gross_qty': 8,
                          'net_qty': 8,
                          'gross_sales': 1600.0,
                          'net_sales': 1600.0,
                        },
                      ],
                      'total_qty': 8,
                      'total_sales': 1600.0,
                    },
                  ],
                  'summary': {
                    'total_qty': 8,
                    'gross_sales': 1600.0,
                    'net_sales': 1600.0,
                    'total_collection': 1680.0,
                  },
                };
              case 'hourly':
                innerData = {
                  'date': '${meta.start} to ${meta.end}',
                  'hours': [
                    {
                      'hour': 9,
                      'label': '09:00 - 10:00',
                      'order_count': 15,
                      'gross_sales': 3333.0,
                      'gst': 166.65,
                      'discount': 0.0,
                      'coupon': 0.0,
                      'net_sales': 3500.0,
                    },
                  ],
                  'summary': {
                    'total_orders': 15,
                    'gross_sales': 3333.0,
                    'net_sales': 3500.0,
                    'total_collection': 3500.0,
                  },
                };
              default:
                innerData = {
                  'summary': _sampleSummaryPayload(
                    grossSales: 9876.54,
                    totalCollection: 9942.04,
                    shiftNumber: 'BG-$jid',
                  ),
                };
            }
            return http.Response(
              jsonEncode({
                'success': true,
                'job_id': jid,
                'report_type': meta.type,
                'start_date': meta.start,
                'end_date': meta.end,
                'completed_at': '${meta.end}T23:00:00.000Z',
                'data': innerData,
              }),
              200,
            );
          }

          return http.Response('Not found: ${req.url.path}', 404);
        });

        ReportService.instance.client = mockHttp;
        TodayReportBackgroundService.instance.client = mockHttp;

        await tester.pumpWidget(const MaterialApp(home: MainScreen()));
        await _pumpFrames(tester);

        Future<void> navigateToReports() async {
          await tester.tap(find.byTooltip('Settings menu'));
          await _pumpFrames(tester);
          await tester.tap(find.text('Reports').last);
          await _pumpFrames(tester);
        }

        await navigateToReports();
        expect(find.byType(ReportsScreen), findsOneWidget);

        // Verify right-corner action bar & permanent View Report button render BEFORE any generation
        expect(find.byKey(const Key('reports_right_corner_actions')), findsOneWidget);
        expect(find.byKey(const Key('reports_view_report_btn')), findsOneWidget);
        expect(find.text('View Report'), findsOneWidget);
        expect(find.byKey(const Key('reports_header_view_pdf_btn')), findsNothing);

        // Clicking permanent View Report opens Saved PDF Reports modal with all 4 categories
        await _tapAndFlushIo(tester, find.byKey(const Key('reports_view_report_btn')));
        await _pumpFrames(tester);
        expect(find.byKey(const Key('reports_saved_pdf_dialog')), findsOneWidget);
        expect(find.byKey(const Key('saved_pdf_category_today')), findsOneWidget);
        expect(find.byKey(const Key('saved_pdf_category_products')), findsOneWidget);
        expect(find.byKey(const Key('saved_pdf_category_category')), findsOneWidget);
        expect(find.byKey(const Key('saved_pdf_category_hourly')), findsOneWidget);
        await tester.tap(find.byKey(const Key('saved_pdf_dialog_close_btn')));
        await _pumpFrames(tester);

        Future<void> select14DaysRange() async {
          await tester.tap(find.byKey(const ValueKey('reports_date_range_selector')));
          await _pumpFrames(tester);
          await tester.tap(find.text('14 Days'));
          await _pumpFrames(tester);
          await tester.tap(find.text('Apply'));
          await _pumpFrames(tester);
        }

        // 1. Today's Report >10 days popup -> Cancel first
        await select14DaysRange();
        expect(find.byKey(const Key('reports_over_10_days_dialog')), findsOneWidget);
        await tester.tap(find.byKey(const Key('bg_report_confirm_cancel_btn')));
        await _pumpFrames(tester);
        expect(generatedBodies.length, 0);

        // 2. Today's Report >10 days -> Proceed (job 101)
        await select14DaysRange();
        await _tapAndFlushIo(
          tester,
          find.byKey(const Key('bg_report_confirm_proceed_btn')),
        );
        expect(generatedBodies.length, 1);
        expect(generatedBodies.last['report_type'], 'today');
        expect(find.byKey(const Key('reports_bg_generation_loader')), findsOneWidget);

        // 3. Switch freely to Product Report while Today's Report generates!
        await tester.tap(find.text('Product Report').first);
        await _pumpFrames(tester);
        expect(recordedRequests.contains('GET /api/reports/products'), isTrue);

        // Trigger Product Report >10 days background generation too (job 102)
        await select14DaysRange();
        expect(find.byKey(const Key('reports_over_10_days_dialog')), findsOneWidget);
        await _tapAndFlushIo(
          tester,
          find.byKey(const Key('bg_report_confirm_proceed_btn')),
        );
        expect(generatedBodies.length, 2);
        expect(generatedBodies.last['report_type'], 'products');
        expect(find.byKey(const Key('reports_bg_generation_loader')), findsOneWidget);

        // 4. Switch to Category Report and trigger background generation with simulated download failure (job 103)
        await tester.tap(find.text('Category Report').first);
        await _pumpFrames(tester);
        failDownloadJobIds.add(103);
        await select14DaysRange();
        expect(find.byKey(const Key('reports_over_10_days_dialog')), findsOneWidget);
        await _tapAndFlushIo(
          tester,
          find.byKey(const Key('bg_report_confirm_proceed_btn')),
        );
        expect(generatedBodies.length, 3);
        expect(generatedBodies.last['report_type'], 'category');

        // Navigate away to Dine In while all 3 background jobs are generating
        await tester.ensureVisible(find.text('Dine In').first);
        await tester.tap(find.text('Dine In').first);
        await _pumpFrames(tester);
        expect(find.byType(ReportsScreen), findsNothing);

        // Complete all 3 jobs on backend -> Poll once!
        jobStatuses[101] = 'Completed';
        jobProgress[101] = 100;
        jobStatuses[102] = 'Completed';
        jobProgress[102] = 100;
        jobStatuses[103] = 'Completed';
        jobProgress[103] = 100;

        await tester.runAsync(() => TodayReportBackgroundService.instance.pollStatusOnce());
        await _pumpFrames(tester);

        // Poll again immediately -> completed jobs 101 & 102 MUST NOT download again!
        await tester.runAsync(() => TodayReportBackgroundService.instance.pollStatusOnce());
        await _pumpFrames(tester);
        expect(downloadCallsForJob[101], 1);
        expect(downloadCallsForJob[102], 1);

        final reportsDir =
            Directory(p.join(tempRoot.path, ExportStorage.appFolder, 'Reports'));
        final dataJsonDir =
            Directory(p.join(tempRoot.path, ExportStorage.appFolder, 'DataJson'));
        expect(reportsDir.existsSync(), isTrue);
        expect(dataJsonDir.existsSync(), isTrue);

        // Two completed reports stored locally (101 Today, 102 Products), while 103 failed download
        expect(TodayReportBackgroundService.instance.readyEntries.length, 2);
        // Immediate View PDF option is removed from notification banner
        expect(
          find.byKey(const Key('today_report_banner_view_pdf_btn')),
          findsNothing,
        );
        final todayJsonPath = TodayReportBackgroundService.instance.readyEntries
            .firstWhere((e) => e.reportType == PosReportType.today)
            .completedReport!
            .jsonPath;
        final todayPdfPath = TodayReportBackgroundService.instance.readyEntries
            .firstWhere((e) => e.reportType == PosReportType.today)
            .completedReport!
            .pdfPath;
        final productJsonPath = TodayReportBackgroundService.instance.readyEntries
            .firstWhere((e) => e.reportType == PosReportType.products)
            .completedReport!
            .jsonPath;
        final productPdfPath = TodayReportBackgroundService.instance.readyEntries
            .firstWhere((e) => e.reportType == PosReportType.products)
            .completedReport!
            .pdfPath;

        expect(File(todayJsonPath).existsSync(), isTrue);
        expect(File(productJsonPath).existsSync(), isTrue);
        expect(File(todayPdfPath).existsSync(), isTrue);
        expect(File(productPdfPath).existsSync(), isTrue);

        // Go to Reports -> Category Report (job 103) shows failed download card + Retry
        await navigateToReports();
        await tester.tap(find.text('Category Report').first);
        await _pumpFrames(tester);
        expect(find.byKey(const Key('reports_bg_failed_card')), findsOneWidget);

        // Tap Retry on Category Report -> retries download without creating a new backend generation job!
        final genCountBeforeRetry = generatedBodies.length;
        await _tapAndFlushIo(
          tester,
          find.byKey(const Key('reports_bg_retry_btn')),
          until: () =>
              TodayReportBackgroundService.instance.readyEntries.length == 3,
        );
        expect(generatedBodies.length, genCountBeforeRetry);
        expect(TodayReportBackgroundService.instance.readyEntries.length, 3);

        final categoryJsonPath = TodayReportBackgroundService.instance.readyEntries
            .firstWhere((e) => e.reportType == PosReportType.category)
            .completedReport!
            .jsonPath;
        final categoryPdfPath = TodayReportBackgroundService.instance.readyEntries
            .firstWhere((e) => e.reportType == PosReportType.category)
            .completedReport!
            .pdfPath;

        // Seed an older historical PDF in IQ POS/Reports to verify older PDFs remain accessible
        // and newest PDF appears first under its category.
        final olderTodayPdf = File(
          p.join(
            reportsDir.path,
            'Todays_Report_2025-12-01_to_2025-12-15_2025-12-16_08-30-00.pdf',
          ),
        )..writeAsBytesSync([0x25, 0x50, 0x44, 0x46, 0x2D, 9]);

        // Category Report ready card must NOT have an immediate View PDF button
        expect(
          find.byKey(const Key('reports_ready_card_view_pdf_btn')),
          findsNothing,
        );
        expect(find.byKey(const Key('reports_ready_card_view_btn')), findsOneWidget);

        // Static right-corner View Report button is always shown without count or View PDF button
        expect(find.byKey(const Key('reports_view_report_btn')), findsOneWidget);
        expect(find.byKey(const Key('reports_header_view_pdf_btn')), findsNothing);

        // Open permanent View Report modal -> verify all 4 categories & downloaded PDFs sorted newest first
        await _tapAndFlushIo(tester, find.byKey(const Key('reports_view_report_btn')));
        await _pumpFrames(tester);
        expect(find.byKey(const Key('reports_saved_pdf_dialog')), findsOneWidget);
        expect(find.byKey(const Key('saved_pdf_category_today')), findsOneWidget);
        expect(find.byKey(const Key('saved_pdf_category_products')), findsOneWidget);
        expect(find.byKey(const Key('saved_pdf_category_category')), findsOneWidget);
        expect(find.byKey(const Key('saved_pdf_category_hourly')), findsOneWidget);

        // Newest Today's Report PDF appears at index 0, older seeded PDF appears at index 1
        final latestTodayWidget = tester.widget<Container>(
          find.byKey(const Key('saved_pdf_item_today_0')),
        );
        expect(latestTodayWidget, isNotNull);
        expect(
          find.descendant(
            of: find.byKey(const Key('saved_pdf_item_today_1')),
            matching: find.text('2025-12-01 to 2025-12-15'),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('saved_pdf_item_today_1')),
            matching: find.textContaining('16 Dec 2025'),
          ),
          findsOneWidget,
        );

        // Tap Open PDF on the historical Today's Report PDF -> opens existing PdfViewerScreen
        await tester.ensureVisible(
          find.byKey(const Key('saved_pdf_open_today_1')),
        );
        await _tapAndFlushIo(
          tester,
          find.byKey(const Key('saved_pdf_open_today_1')),
        );
        expect(find.byType(PdfViewerScreen), findsOneWidget);
        await tester.tap(find.text('Back to POS').first);
        await _pumpFrames(tester);
        expect(find.byType(PdfViewerScreen), findsNothing);
        // After Back to POS, View Report dialog was popped -> reopen it cleanly and tap View Data on Product Report
        await _tapAndFlushIo(tester, find.byKey(const Key('reports_view_report_btn')));
        await _pumpFrames(tester);
        await tester.ensureVisible(
          find.byKey(const Key('saved_pdf_data_products_0')),
        );
        await _tapAndFlushIo(
          tester,
          find.byKey(const Key('saved_pdf_data_products_0')),
          until: () => !File(productJsonPath).existsSync(),
        );
        await _pumpFrames(tester);

        // Renders Product Report data cleanly from DataJson!
        expect(find.textContaining('Latte Special BG-102'), findsWidgets);

        // Post-render deletes ONLY Product Report's .json; Today & Category .json AND all PDFs remain!
        expect(File(productJsonPath).existsSync(), isFalse);
        expect(File(todayJsonPath).existsSync(), isTrue);
        expect(File(categoryJsonPath).existsSync(), isTrue);
        expect(File(productPdfPath).existsSync(), isTrue);
        expect(File(todayPdfPath).existsSync(), isTrue);
        expect(File(categoryPdfPath).existsSync(), isTrue);
        expect(olderTodayPdf.existsSync(), isTrue);
        expect(find.byKey(const Key('reports_header_view_pdf_btn')), findsNothing);
        expect(find.byKey(const Key('reports_view_report_btn')), findsOneWidget);

        // Also start Hourly Report (job 104) while away and test Banner View!
        await tester.ensureVisible(find.text('Dine In').first);
        await tester.tap(find.text('Dine In').first);
        await _pumpFrames(tester);

        jobStatuses[104] = 'Completed';
        jobProgress[104] = 100;
        await tester.runAsync(() async {
          await TodayReportBackgroundService.instance.startGeneration(
            reportType: PosReportType.hourly,
            startDate: DateTime(2026, 3, 1),
            endDate: DateTime(2026, 3, 15),
          );
        });
        await _pumpFrames(tester);

        expect(
          find.byKey(const Key('today_report_top_notification_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('today_report_banner_view_pdf_btn')),
          findsNothing,
        );
        expect(find.text('Hourly Report generated successfully'), findsOneWidget);

        final hourlyJsonPath = TodayReportBackgroundService.instance.bannerReport!.jsonPath;
        final hourlyPdfPath = TodayReportBackgroundService.instance.bannerReport!.pdfPath;
        expect(File(hourlyJsonPath).existsSync(), isTrue);

        // Click View on banner -> navigates to Reports showing Hourly Report and deletes ONLY hourly JSON
        await _tapAndFlushIo(
          tester,
          find.byKey(const Key('today_report_banner_view_btn')),
          until: () => !File(hourlyJsonPath).existsSync(),
        );
        await _pumpFrames(tester);
        expect(find.byType(ReportsScreen), findsOneWidget);
        expect(find.textContaining('09:00 - 10:00'), findsWidgets);
        expect(File(hourlyJsonPath).existsSync(), isFalse);
        expect(File(hourlyPdfPath).existsSync(), isTrue);
        // Today & Category JSONs STILL untouched in DataJson!
        expect(File(todayJsonPath).existsSync(), isTrue);
        expect(File(categoryJsonPath).existsSync(), isTrue);

        tester.takeException();
      },
    );
  });
}
